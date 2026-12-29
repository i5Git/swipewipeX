import Photos
import SwiftUI

@main
struct SwipewipeCleanupApp: App {
    @StateObject private var library = PhotoLibraryStore()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(library)
                .preferredColorScheme(.dark)
#if SIMULATOR_SMOKE && targetEnvironment(simulator)
                .task {
                    while library.isLoading { try? await Task.sleep(nanoseconds: 100_000_000) }
                    library.beginRandomForty()
                    guard let first = library.currentSwipeAsset, library.swipeAssets.count >= 2 else {
                        fatalError("Missing test photos")
                    }
                    library.decideCurrent(.delete, input: "test")
                    precondition(library.currentDeletionAssets.map(\.localIdentifier) == [first.localIdentifier])
                    library.undoLastDecision()
                    precondition(library.currentDeletionAssets.isEmpty && library.currentMonthProgress.done == 0)
                    library.decideCurrent(.delete, input: "test")
                    while library.currentSwipeAsset != nil { library.decideCurrent(.keep, input: "test") }
                    precondition(library.currentDeletionAssets.count == 1)
                    library.removeFromQueue(first)
                    precondition(library.currentDeletionAssets.isEmpty)
                    library.undoLastDecision()
                    precondition(library.currentSwipeAsset != nil)
                    try! "passed".write(to: URL.documentsDirectory.appending(path: "passed"), atomically: true, encoding: .utf8)
                }
#endif
        }
    }
}

import Photos
import SwiftUI
import UIKit

private enum Palette {
    static let background = Color(red: 0.035, green: 0.035, blue: 0.04)
    static let peach = Color(red: 0.97, green: 0.79, blue: 0.67)
    static let purple = Color(red: 0.66, green: 0.43, blue: 0.91)
    static let mint = Color(red: 0.50, green: 0.93, blue: 0.67)
    static let yellow = Color(red: 0.96, green: 0.80, blue: 0.36)
    static let teal = Color(red: 0.17, green: 0.77, blue: 0.68)
}

struct RootView: View {
    @EnvironmentObject private var library: PhotoLibraryStore
    @Environment(\.scenePhase) private var phase
    @State private var selectedTab = 0

    var body: some View {
        Group {
            switch library.authorizationStatus {
            case .authorized, .limited:
                TabView(selection: $selectedTab) {
                    HomeView().tabItem { Label("Clean", systemImage: "sparkles") }.tag(0)
                    MemoriesView().tabItem { Label("Today", systemImage: "sun.max") }.tag(1)
                    BookmarksView().tabItem { Label("Saved", systemImage: "bookmark") }.tag(2)
                    StatsView().tabItem { Label("Stats", systemImage: "chart.line.uptrend.xyaxis") }.tag(3)
                }
                .tint(Palette.peach)
            case .notDetermined:
                PermissionView(action: library.requestAccess)
            default:
                PermissionView(action: library.requestAccess, denied: true)
            }
        }
        .background(Palette.background.ignoresSafeArea())
        .onChange(of: phase) { newPhase in
            if newPhase == .active && library.activeMonth == nil {
                library.refreshAuthorizationAndLibrary()
            }
        }
        .fullScreenCover(item: Binding(get: { library.activeMonth }, set: { if $0 == nil { library.finishSessionWithoutDeletion() } })) { month in
            Group {
                if let result = library.lastResult {
                    ResultView(result: result) { library.dismissResult() }
                } else {
                    SwipeFlowView(month: month)
                }
            }
            .animation(.easeInOut(duration: 0.24), value: library.lastResult?.id)
            .environmentObject(library)
        }
        .alert("Photo Library", isPresented: Binding(get: { library.activeMonth == nil && library.alertMessage != nil }, set: { if !$0 { library.alertMessage = nil } })) {
            Button("OK", role: .cancel) { library.clearAlert() }
        } message: { Text(library.alertMessage ?? "") }
    }
}

struct PermissionView: View {
    let action: () -> Void
    var denied = false
    var body: some View {
        VStack(spacing: 22) {
            Image(systemName: "photo.stack").font(.system(size: 48, weight: .light)).foregroundStyle(Palette.peach)
            Text("Let’s clean up your camera roll.").font(.system(size: 28, weight: .bold, design: .rounded)).multilineTextAlignment(.center)
            Text(denied ? "Swipewipe needs Photos access to show your pictures and remove the ones you choose." : "Your photos stay in your library. Swipe left to queue a photo for deletion, or right to keep it.")
                .font(.body).foregroundStyle(.white.opacity(0.7)).multilineTextAlignment(.center)
            Button {
                if denied, let url = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(url)
                } else { action() }
            } label: {
                Text(denied ? "Open Settings" : "Allow Photo Access")
                    .font(.headline).foregroundStyle(.black).padding(.vertical, 16).frame(maxWidth: .infinity)
                    .background(Palette.mint, in: Capsule())
            }
        }
        .padding(28).frame(maxWidth: .infinity, maxHeight: .infinity).background(Palette.background.ignoresSafeArea())
    }
}

private struct PressStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduced
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduced ? 0.96 : 1)
            .opacity(configuration.isPressed ? 0.8 : 1)
            .animation(.spring(response: 0.24, dampingFraction: 0.76), value: configuration.isPressed)
    }
}

struct HomeView: View {
    @EnvironmentObject private var library: PhotoLibraryStore
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var showDiagnostics = false
    @State private var unfinishedOnly = false

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    HStack {
                        Text("swipewipe").font(.system(size: 34, weight: .black, design: .rounded)).tracking(-1.5)
                        Spacer()
                        Button { showDiagnostics = true } label: {
                            Image(systemName: "ellipsis").frame(width: 44, height: 44)
                                .background(.white.opacity(0.08), in: Circle())
                        }.accessibilityLabel("Diagnostic logs")
                    }
                    quickStart
                    HStack {
                        Text("By month").font(.title2.bold())
                        Spacer()
                        Button {
                            withAnimation(reduced ? nil : .easeInOut(duration: 0.24)) { unfinishedOnly.toggle() }
                        } label: {
                            Label(unfinishedOnly ? "Unfinished" : "All months",
                                  systemImage: unfinishedOnly ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                                .font(.subheadline.bold()).frame(minHeight: 44)
                        }
                    }
                    if library.isLoading && library.months.isEmpty {
                        ProgressView("Finding photos…").frame(maxWidth: .infinity).padding(.top, 40)
                    } else if library.months.isEmpty {
                        EmptyLibraryCard()
                    } else if unfinishedOnly && library.completedMonthIDs.count == library.months.count {
                        EmptyMessageView(title: "All caught up", icon: "checkmark.circle.fill", message: "Choose All months to review a month again.")
                    } else {
                        ForEach(library.months.filter { !unfinishedOnly || !library.completedMonthIDs.contains($0.id) }) { month in
                            MonthCard(month: month, done: library.progress(for: month).done,
                                      complete: library.completedMonthIDs.contains(month.id)) {
                                library.begin(month)
                            }
                            .transition(reduced ? .opacity : .opacity.combined(with: .scale(scale: 0.95)))
                        }
                    }
                }
                .buttonStyle(PressStyle())
                .padding(18).frame(maxWidth: 720).frame(maxWidth: .infinity)
                .disabled(library.isLoading)
            }
            .background(Palette.background)
            .toolbar(.hidden, for: .navigationBar)
            .refreshable {
                library.loadLibrary()
                while library.isLoading && !Task.isCancelled { try? await Task.sleep(nanoseconds: 80_000_000) }
            }
            .sheet(isPresented: $showDiagnostics) { DiagnosticsView() }
        }
    }

    private var quickStart: some View {
        Button { library.beginRandomForty() } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 10) {
                    Label("QUICK CLEAN", systemImage: "shuffle").font(.caption.bold()).tracking(1)
                    Text("Random \(min(40, library.allAssets.count))")
                        .font(.system(size: 31, weight: .black, design: .rounded)).minimumScaleFactor(0.65).lineLimit(1)
                    Label("Start swiping", systemImage: "arrow.right.circle.fill").font(.subheadline.bold())
                }
                Spacer()
                ZStack {
                    ForEach(0..<3, id: \.self) { i in
                        if library.allAssets.count > i {
                            let index = (library.allAssets.count - 1) * (i + 1) / 3
                            AssetThumbnail(asset: library.allAssets[index], cornerRadius: 10)
                                .frame(width: 68, height: 91)
                                .overlay(RoundedRectangle(cornerRadius: 10).stroke(.white, lineWidth: 3))
                                .shadow(color: .black.opacity(0.22), radius: 6, y: 5)
                                .rotationEffect(.degrees(Double(i - 1) * 13))
                                .offset(x: CGFloat(i - 1) * 14)
                        }
                    }
                }.frame(width: 102, height: 112).accessibilityHidden(true)
            }
            .foregroundStyle(.black).padding(20)
            .background(LinearGradient(colors: [Palette.peach, Color(red: 0.84, green: 0.72, blue: 1)],
                                       startPoint: .topLeading, endPoint: .bottomTrailing),
                        in: RoundedRectangle(cornerRadius: 26, style: .continuous))
        }.disabled(library.allAssets.isEmpty)
    }
}

private struct MonthCard: View {
    let month: PhotoMonth
    let done: Int
    let complete: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                if let cover = month.assets.last {
                    AssetThumbnail(asset: cover, cornerRadius: 14).frame(width: 64, height: 68).accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text(month.title).font(.system(.headline, design: .rounded).bold())
                    Text(subtitle).font(.subheadline.monospacedDigit()).foregroundStyle(complete ? Palette.mint : .white.opacity(0.62))
                }
                Spacer(minLength: 0)
                ZStack {
                    Circle().stroke(.white.opacity(0.1), lineWidth: 3)
                    Circle().trim(from: 0, to: CGFloat(done) / CGFloat(max(1, month.assets.count)))
                        .stroke(complete ? Palette.mint : Palette.peach, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    Image(systemName: complete ? "checkmark" : "arrow.right").font(.caption.bold())
                }.frame(width: 32, height: 32).padding(.trailing, 8)
            }
            .foregroundStyle(.white).padding(10).frame(maxWidth: .infinity, alignment: .leading)
            .background(.white.opacity(0.065), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
    }

    private var subtitle: String {
        if complete { return "Complete · Review again" }
        if done == month.assets.count { return "Review selections" }
        return done == 0 ? "\(month.assets.count) photos" : "\(done) of \(month.assets.count) reviewed"
    }
}

struct SwipeFlowView: View {
    @EnvironmentObject private var library: PhotoLibraryStore
    let month: PhotoMonth
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var drag: CGFloat = 0
    @GestureState private var tracking = false
    @State private var departing = false
    @State private var ready = Set<String>()
    @State private var width: CGFloat = 360
    @State private var impact = UIImpactFeedbackGenerator(style: .light)

    private var threshold: CGFloat { min(130, width * 0.27) }
    private var strength: CGFloat { min(1, abs(drag) / threshold) }
    private var visible: [PHAsset] { Array(library.swipeAssets.dropFirst(library.swipeIndex).prefix(2)) }
    private var loaded: Bool {
        guard let asset = library.currentSwipeAsset else { return false }
        return ready.contains(asset.localIdentifier)
    }
    @State private var showPhotoInfo = false
    @State private var showDeleteConfirmation = false

    private var isReviewing: Bool { library.currentSwipeAsset == nil }

    var body: some View {
        ZStack {
            Palette.background.ignoresSafeArea()
            if isReviewing {
                ReviewQueueView(month: month, showDeleteConfirmation: $showDeleteConfirmation)
            } else {
                swipeScreen.transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.22), value: isReviewing)
        .preferredColorScheme(.dark)
        .allowsHitTesting(!departing && !library.isDeleting)
        .alert("Photo Library", isPresented: Binding(get: { library.alertMessage != nil }, set: { if !$0 { library.clearAlert() } })) {
            Button("OK", role: .cancel) { library.clearAlert() }
        } message: { Text(library.alertMessage ?? "") }
        .sheet(isPresented: $showPhotoInfo) {
            Group {
                if let asset = library.currentSwipeAsset { PhotoInfoSheet(asset: asset) }
            }
            .presentationDetents([.medium])
        }
        .confirmationDialog("Delete \(library.swipeQueue.count) photos?", isPresented: $showDeleteConfirmation, titleVisibility: .visible) {
            Button("Delete Photos", role: .destructive) { library.confirmDeletion() }
            Button("Go Back", role: .cancel) { }
        } message: {
            Text("Photos will be moved to Recently Deleted. You can review the selection before confirming.")
        }
        .overlay {
            if library.isDeleting {
                ZStack { Color.black.opacity(0.65).ignoresSafeArea(); ProgressView("Deleting photos…").tint(Palette.peach) }
            }
        }
        .onAppear { library.logCurrentPhotoPresentation(source: "view-appeared") }
        .onChange(of: library.currentSwipeAsset?.localIdentifier) { _ in
            library.logCurrentPhotoPresentation(source: "current-asset-changed")
        }
    }

    private var swipeScreen: some View {
        let progress = library.currentMonthProgress
        return VStack(spacing: 10) {
            HStack(spacing: 0) {
                Button { library.finishSessionWithoutDeletion() } label: {
                    Image(systemName: "chevron.down").frame(width: 44, height: 44)
                }.accessibilityLabel("Return to months")
                VStack(spacing: 2) {
                    Text(month.title).font(.headline).lineLimit(1)
                    Text("\(progress.done + 1) of \(progress.total)  ·  \(library.swipeQueue.count) queued")
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }.frame(maxWidth: .infinity)
                Button { showPhotoInfo = true } label: {
                    Image(systemName: "info.circle").frame(width: 44, height: 44)
                }.accessibilityLabel("Photo details")
                Button {
                    withAnimation(reduced ? .easeOut(duration: 0.15) : .spring(response: 0.36, dampingFraction: 0.85)) {
                        library.undoLastDecision()
                    }
                } label: {
                    Image(systemName: "arrow.uturn.backward").frame(width: 44, height: 44)
                }.disabled(!library.canUndo).accessibilityLabel("Undo last swipe")
            }
            ProgressView(value: Double(progress.done), total: Double(max(1, progress.total)))
                .tint(Palette.peach).animation(.easeOut(duration: 0.22), value: progress.done)
                .padding(.horizontal, 8)
            GeometryReader { proxy in
                ZStack {
                    ForEach(visible, id: \.localIdentifier) { asset in
                        card(asset, front: asset.localIdentifier == library.currentSwipeAsset?.localIdentifier)
                    }
                }
                .onAppear { width = max(1, proxy.size.width) }
                .onChange(of: proxy.size.width) { width = max(1, $0) }
            }.padding(.vertical, 8)
            controls
        }
        .buttonStyle(PressStyle())
        .padding(.horizontal, 16).padding(.bottom, 12)
        .foregroundStyle(.white)
        .onChange(of: tracking) { active in
            if !active && !departing && drag != 0 { resetDrag() }
        }
    }

    private func card(_ asset: PHAsset, front: Bool) -> some View {
        let tint = drag < 0 ? Palette.purple : Palette.mint
        let depth = reduced || front ? 0 : 1 - strength
        return AssetThumbnail(asset: asset, contentMode: .aspectFit, cornerRadius: 24, diagnosticContext: "swipe-card") {
            ready.insert(asset.localIdentifier)
        }
        .background(Color(white: 0.085), in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay {
            if front && drag != 0 {
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .strokeBorder(tint, lineWidth: 3).background(tint.opacity(0.09), in: RoundedRectangle(cornerRadius: 24))
                    .overlay(alignment: .top) {
                        DecisionStamp(title: drag < 0 ? "DELETE" : "KEEP", color: tint)
                            .background(.black.opacity(0.72), in: RoundedRectangle(cornerRadius: 10)).padding(24)
                    }.opacity(Double(strength))
            }
        }
        .scaleEffect(1 - 0.055 * depth)
        .rotationEffect(.degrees(reduced || !front ? 0 : Double(drag / width) * 13))
        .offset(x: front && !reduced ? drag : 0, y: 10 * depth)
        .opacity(front ? (departing && reduced ? 0 : 1) : 1 - Double(depth) * 0.5)
        .zIndex(front ? 1 : 0)
        .transition(.asymmetric(insertion: .opacity, removal: .identity))
        .contentShape(Rectangle())
        .gesture(swipeGesture)
        .allowsHitTesting(front && loaded)
        .accessibilityHidden(!front)
        .accessibilityLabel(asset.creationDate?.formatted(date: .long, time: .shortened) ?? "Photo")
    }

    private var swipeGesture: some Gesture {
        DragGesture(minimumDistance: 8)
            .updating($tracking) { _, state, _ in state = true }
            .onChanged { value in
                guard !departing, loaded else { return }
                let x = value.translation.width
                if abs(drag) < threshold && abs(x) >= threshold { impact.impactOccurred() }
                drag = x
            }
            .onEnded { value in
                let x = value.translation.width
                let projected = value.predictedEndTranslation.width
                let flick = abs(x) > 42 && abs(projected) > threshold * 1.5 && x * projected > 0
                guard abs(x) > abs(value.translation.height), abs(x) >= threshold || flick else {
                    resetDrag()
                    return
                }
                decide(x < 0 ? .delete : .keep, input: x < 0 ? "swipe-left" : "swipe-right")
            }
    }

    private var controls: some View {
        HStack(spacing: 12) {
            action("Delete", icon: "trash.fill", color: Palette.purple, decision: .delete)
            if let asset = library.currentSwipeAsset {
                let saved = library.isBookmarked(asset)
                Button {
                    UISelectionFeedbackGenerator().selectionChanged()
                    library.toggleBookmark(asset)
                } label: {
                    Image(systemName: saved ? "bookmark.fill" : "bookmark")
                        .font(.title3.bold()).foregroundStyle(saved ? .black : Palette.peach)
                        .frame(width: 52, height: 52)
                        .background(saved ? Palette.peach : Palette.peach.opacity(0.14), in: Circle())
                        .scaleEffect(saved && !reduced ? 1.08 : 1)
                        .animation(.spring(response: 0.3, dampingFraction: 0.55), value: saved)
                }.accessibilityLabel(saved ? "Remove bookmark" : "Bookmark")
            }
            action("Keep", icon: "heart.fill", color: Palette.mint, decision: .keep)
        }.disabled(tracking).padding(.vertical, 4)
    }

    private func action(_ title: String, icon: String, color: Color, decision: PhotoDecision) -> some View {
        Button { decide(decision, input: "button-" + decision.rawValue) } label: {
            Label(title, systemImage: icon).font(.headline).lineLimit(1).minimumScaleFactor(0.7)
                .foregroundStyle(.black).frame(maxWidth: .infinity, minHeight: 54)
                .background(color, in: Capsule())
        }
        .disabled(decision == .delete && !loaded)
        .opacity(decision == .delete && !loaded ? 0.4 : 1)
        .accessibilityHint(decision == .delete ? "Adds to the review queue" : "Keep this photo")
    }

    private func resetDrag() {
        withAnimation(reduced ? .easeOut(duration: 0.1) : .spring(response: 0.34, dampingFraction: 0.78)) { drag = 0 }
    }

    private func decide(_ decision: PhotoDecision, input: String) {
        guard !departing, let asset = library.currentSwipeAsset, loaded || decision == .keep else { return }
        if abs(drag) < threshold { impact.impactOccurred() }
        withAnimation(.easeOut(duration: reduced ? 0.12 : 0.21)) {
            departing = true
            drag = (decision == .keep ? 1 : -1) * (width * 1.5 + 100)
        }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: reduced ? 120_000_000 : 210_000_000)
            guard library.activeMonth?.id == month.id, library.currentSwipeAsset?.localIdentifier == asset.localIdentifier else { return }
            ready.remove(asset.localIdentifier)
            library.decideCurrent(decision, input: input)
            drag = 0
            departing = false
            impact.prepare()
        }
    }
}

struct DecisionStamp: View {
    let title: String
    let color: Color
    var body: some View {
        Text(title).font(.system(size: 24, weight: .black, design: .rounded)).padding(.horizontal, 12).padding(.vertical, 8)
            .overlay(RoundedRectangle(cornerRadius: 9).stroke(color, lineWidth: 4)).foregroundStyle(color)
    }
}

struct ReviewQueueView: View {
    @EnvironmentObject private var library: PhotoLibraryStore
    let month: PhotoMonth
    @Binding var showDeleteConfirmation: Bool

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button { library.finishSessionWithoutDeletion() } label: { Label("MONTHS", systemImage: "chevron.left").font(.caption.weight(.bold)) }
                Spacer()
                Text(month.title.uppercased()).font(.caption.weight(.bold)).lineLimit(1).foregroundStyle(.white.opacity(0.75))
                Spacer()
                Button { library.undoLastDecision() } label: {
                    Label("Undo", systemImage: "arrow.uturn.backward").frame(minHeight: 44)
                }.disabled(!library.canUndo)
            }
            .foregroundStyle(.white).padding(.horizontal, 20).padding(.top, 12).padding(.bottom, 12)
            if library.swipeQueue.isEmpty {
                Spacer()
                Image(systemName: "checkmark.circle.fill").font(.system(size: 56)).foregroundStyle(Palette.mint)
                Text(month.displayName == "Random 40" ? "Selection complete" : "Month complete").font(.system(size: 28, weight: .bold, design: .rounded)).padding(.top, 16)
                Text(month.displayName == "Random 40" ? "You kept every photo in this selection." : "You kept every photo in this month.").font(.subheadline).foregroundStyle(.white.opacity(0.65)).padding(.top, 4)
                Spacer()
                Button { library.finishSessionWithoutDeletion() } label: { Text("Return Home").font(.headline.weight(.bold)).foregroundStyle(.black).frame(maxWidth: .infinity).padding(.vertical, 17).background(Palette.mint, in: Capsule()) }
                    .padding(.horizontal, 20).padding(.bottom, 20)
            } else {
                Text("Give them one last look.").font(.system(size: 24, weight: .bold, design: .rounded)).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 20).padding(.bottom, 10)
                Text("Tap a photo to remove it from the deletion list.").font(.subheadline).foregroundStyle(.white.opacity(0.62)).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 20).padding(.bottom, 16)
                ScrollView {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 5), count: 3), spacing: 5) {
                        ForEach(library.currentDeletionAssets, id: \.localIdentifier) { asset in
                            Button { withAnimation(.easeOut(duration: 0.22)) { library.removeFromQueue(asset) } } label: {
                                ZStack(alignment: .bottomTrailing) {
                                    AssetThumbnail(asset: asset, cornerRadius: 3)
                                    Image(systemName: "trash.fill").font(.caption2).padding(7).background(Palette.purple, in: Circle()).foregroundStyle(.white).padding(5)
                                }
                                .aspectRatio(1, contentMode: .fit)
                            }.buttonStyle(.plain)
                        }
                    }.padding(.horizontal, 10).padding(.bottom, 18)
                }
                Spacer(minLength: 6)
                Button { showDeleteConfirmation = true } label: {
                    Text("Delete \(library.swipeQueue.count) Photos")
                        .font(.system(size: 18, weight: .black, design: .rounded)).foregroundStyle(.white)
                        .frame(maxWidth: .infinity).padding(.vertical, 17).background(Palette.purple, in: Capsule())
                }
                .padding(.horizontal, 20).padding(.bottom, 18)
            }
        }
    }
}

struct PhotoInfoSheet: View {
    let asset: PHAsset
    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            Text("Photo details").font(.title2.bold())
            if let date = asset.creationDate { Label(date.formatted(date: .complete, time: .shortened), systemImage: "calendar") }
            Label("\(asset.pixelWidth) × \(asset.pixelHeight)", systemImage: "viewfinder")
            Label(AssetInfo.bytes(asset), systemImage: "externaldrive")
            Spacer()
        }.padding(24).frame(maxWidth: .infinity, alignment: .leading).background(Palette.background)
    }
}

@MainActor
private enum AssetInfo {
    static func bytes(_ asset: PHAsset) -> String { PhotoLibraryStore.byteString(PhotoLibraryStore.estimatedBytes(for: asset)) }
}

struct MemoriesView: View {
    @EnvironmentObject private var library: PhotoLibraryStore
    @State private var selectedPhoto: SelectedPhoto?
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 5), count: 3)

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("On this day").font(.system(size: 32, weight: .black, design: .rounded)).tracking(-1)
                    Text(Date.now.formatted(.dateTime.month(.wide).day())).font(.headline).foregroundStyle(Palette.peach)
                    Text("Photos from this date in your library, across the years.").font(.subheadline).foregroundStyle(.white.opacity(0.65))
                    if library.onThisDayAssets.isEmpty {
                        EmptyMessageView(title: "No memories today", icon: "sun.max", message: "When your library has photos from this date, they’ll show up here.")
                            .padding(.top, 40)
                    } else {
                        LazyVGrid(columns: columns, spacing: 5) {
                            ForEach(library.onThisDayAssets, id: \.localIdentifier) { asset in
                                Button { selectedPhoto = SelectedPhoto(asset: asset) } label: { AssetThumbnail(asset: asset, cornerRadius: 4).aspectRatio(1, contentMode: .fit).overlay(alignment: .bottomLeading) {
                                    if let date = asset.creationDate { Text(date.formatted(.dateTime.year())).font(.caption2.bold()).padding(4).background(.black.opacity(0.5), in: Capsule()).padding(4) }
                                } }.buttonStyle(.plain)
                            }
                        }
                    }
                }.padding(18)
            }.background(Palette.background).toolbar(.hidden, for: .navigationBar)
        }
        .sheet(item: $selectedPhoto) { photo in PhotoDetailSheet(asset: photo.asset) }
    }
}

struct BookmarksView: View {
    @EnvironmentObject private var library: PhotoLibraryStore
    @State private var selectedPhoto: SelectedPhoto?
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 5), count: 3)

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("Bookmarks").font(.system(size: 32, weight: .black, design: .rounded)).tracking(-1)
                    Text("Save a photo to come back to it later.").font(.subheadline).foregroundStyle(.white.opacity(0.65))
                    if library.bookmarkedAssets.isEmpty {
                        EmptyMessageView(title: "Nothing saved yet", icon: "bookmark", message: "Tap the bookmark while swiping to set a photo aside.")
                            .padding(.top, 40)
                    } else {
                        LazyVGrid(columns: columns, spacing: 5) {
                            ForEach(library.bookmarkedAssets, id: \.localIdentifier) { asset in
                                Button { selectedPhoto = SelectedPhoto(asset: asset) } label: {
                                    AssetThumbnail(asset: asset, cornerRadius: 4).aspectRatio(1, contentMode: .fit)
                                        .overlay(alignment: .topTrailing) { Image(systemName: "bookmark.fill").font(.caption).foregroundStyle(Palette.mint).padding(6) }
                                }.buttonStyle(.plain)
                            }
                        }
                    }
                }.padding(18)
            }.background(Palette.background).toolbar(.hidden, for: .navigationBar)
        }
        .sheet(item: $selectedPhoto) { photo in PhotoDetailSheet(asset: photo.asset) }
    }
}

private struct SelectedPhoto: Identifiable {
    let asset: PHAsset
    var id: String { asset.localIdentifier }
}

struct PhotoDetailSheet: View {
    @EnvironmentObject private var library: PhotoLibraryStore
    @Environment(\.dismiss) private var dismiss
    let asset: PHAsset

    var body: some View {
        VStack(spacing: 14) {
            AssetThumbnail(asset: asset, contentMode: .aspectFit, cornerRadius: 12).frame(maxHeight: 360)
            if let date = asset.creationDate { Text(date.formatted(date: .complete, time: .shortened)).font(.subheadline).foregroundStyle(.white.opacity(0.7)) }
            Button { library.toggleBookmark(asset); dismiss() } label: {
                Label(library.isBookmarked(asset) ? "Remove Bookmark" : "Bookmark Photo", systemImage: library.isBookmarked(asset) ? "bookmark.slash" : "bookmark")
                    .font(.headline).foregroundStyle(.black).frame(maxWidth: .infinity).padding(15).background(Palette.mint, in: Capsule())
            }
        }.padding(20).background(Palette.background).presentationDetents([.medium, .large])
    }
}

struct StatsView: View {
    @EnvironmentObject private var library: PhotoLibraryStore
    private var completedCount: Int { library.completedMonthIDs.count }
    private var monthCount: Int { library.months.count }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Text("Your progress").font(.system(size: 32, weight: .black, design: .rounded)).tracking(-1)
                    Text("A little lighter, one month at a time.").font(.subheadline).foregroundStyle(.white.opacity(0.65))
                    HStack(spacing: 12) {
                        StatTile(value: "\(library.deletedCount)", label: "photos deleted", color: Palette.peach)
                        StatTile(value: PhotoLibraryStore.byteString(library.savedBytes), label: "space saved", color: Palette.mint)
                    }
                    HStack(spacing: 12) {
                        StatTile(value: "\(completedCount)/\(monthCount)", label: "months finished", color: Palette.yellow)
                        StatTile(value: "\(library.bookmarkedIDs.count)", label: "bookmarks", color: Palette.teal)
                    }
                    Text("Months").font(.title3.bold()).padding(.top, 6)
                    ForEach(library.months) { month in
                        let progress = library.progress(for: month)
                        HStack {
                            Text(month.title).font(.headline)
                            Spacer()
                            if library.completedMonthIDs.contains(month.id) {
                                Text("DONE").font(.caption.bold()).foregroundStyle(Palette.mint)
                            } else {
                                Text("\(progress.done) / \(progress.total)").font(.subheadline.monospacedDigit()).foregroundStyle(.white.opacity(0.6))
                            }
                        }.padding(.vertical, 8)
                    }
                }.padding(18)
            }.background(Palette.background).toolbar(.hidden, for: .navigationBar)
        }
    }
}

struct StatTile: View {
    let value: String
    let label: String
    let color: Color
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(value).font(.system(size: 25, weight: .black, design: .rounded)).minimumScaleFactor(0.7).lineLimit(1)
            Text(label).font(.caption.weight(.medium)).opacity(0.72)
        }.foregroundStyle(.black).frame(maxWidth: .infinity, alignment: .leading).padding(16)
            .background(color, in: RoundedRectangle(cornerRadius: 17, style: .continuous))
    }
}

struct EmptyMessageView: View {
    let title: String
    let icon: String
    let message: String
    var body: some View {
        VStack(spacing: 11) {
            Image(systemName: icon).font(.system(size: 34, weight: .light)).foregroundStyle(Palette.peach)
            Text(title).font(.headline)
            Text(message).font(.subheadline).foregroundStyle(.white.opacity(0.62)).multilineTextAlignment(.center)
        }.frame(maxWidth: .infinity).padding(24)
    }
}

struct ResultView: View {
    @EnvironmentObject private var library: PhotoLibraryStore
    let result: CleanupResult
    let returnHome: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var appeared = false

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 76)).foregroundStyle(Palette.mint)
                    .scaleEffect(appeared || reduced ? 1 : 0.55)
                    .padding(.top, 44)
                Text(result.monthTitle).font(.headline).foregroundStyle(Palette.peach)
                Text("\(result.count) \(result.count == 1 ? "photo" : "photos") deleted")
                    .font(.system(.largeTitle, design: .rounded).bold())
                Text("You can recover these photos from Recently Deleted in Photos.")
                    .foregroundStyle(.secondary)
                HStack {
                    StatTile(value: PhotoLibraryStore.byteString(result.bytes), label: "This session", color: Palette.mint)
                    StatTile(value: PhotoLibraryStore.byteString(library.savedBytes), label: "All sessions", color: Palette.peach)
                }.padding(.top, 12)
                Text("\(library.deletedCount) photos deleted in total").font(.subheadline).foregroundStyle(.secondary)
            }.multilineTextAlignment(.center).padding(22)
        }
        .safeAreaInset(edge: .bottom) {
            Button(action: returnHome) {
                Text("Return Home").font(.headline).foregroundStyle(.black)
                    .frame(maxWidth: .infinity).padding(.vertical, 17).background(Palette.mint, in: Capsule())
            }.buttonStyle(PressStyle()).padding(20)
        }
        .background(Palette.background.ignoresSafeArea())
        .onAppear {
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            withAnimation(.spring(response: 0.48, dampingFraction: 0.64)) { appeared = true }
        }
    }
}

struct EmptyLibraryCard: View {
    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "photo.on.rectangle.angled").font(.system(size: 32)).foregroundStyle(Palette.peach)
            Text("No photos to sort").font(.title3.bold())
            Text("If you chose limited access, add photos in Settings or grant access to more of your library.").font(.subheadline).foregroundStyle(.white.opacity(0.62)).multilineTextAlignment(.center)
        }.frame(maxWidth: .infinity).padding(30).background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 20))
    }
}

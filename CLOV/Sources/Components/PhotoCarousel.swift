import SwiftUI

/// One photo at a time with page dots. Swipe to browse; optionally
/// auto-advances every `CarouselAutoAdvance.interval` seconds until the first
/// tap, horizontal swipe or hold, which stops it for the lifetime of this
/// instance. Vertical scrolling past the carousel does not count.
struct PhotoCarousel: View {
    let urls: [URL]
    @Binding var currentIndex: Int
    var autoAdvance: Bool = false
    /// When true a touch, swipe or hold does not end auto-advance for good; the parent pauses it
    /// (by flipping `autoAdvance`) while a press lasts, and the 3 s timer restarts after each page change.
    var keepsRotatingAfterTouch: Bool = false
    var contentMode: ContentMode = .fill
    var accessibilityIdentifier: String = "photo-carousel"
    /// Called on a tap, from the carousel's own gesture (a parent's tap gesture is not reliably reached through the paged TabView).
    var onTap: (() -> Void)?
    /// Called on a double tap. VoiceOver gets it as the "Open voting" action, since its own double tap activates.
    var onDoubleTap: (() -> Void)?
    var prioritizesSelectedPhoto = false
    var onPhotoDisplay: (() -> Void)?
    /// False when the caller draws the page dots itself, outside the photo (feed posts).
    var showsPageDots = true
    /// VoiceOver action names for the tap and double-tap handlers.
    var tapActionName = "Open"
    var doubleTapActionName = "Open voting"

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOverEnabled
    @Environment(\.accessibilitySwitchControlEnabled) private var switchControlEnabled
    @State private var logic: CarouselAutoAdvance
    @Environment(\.scenePhase) private var scenePhase
    /// Inactive tabs stay mounted at opacity 0, so `onDisappear` never fires for them.
    @Environment(\.isTabActive) private var isTabActive
    @State private var isOnScreen = false
    @State private var hasDisplayedPhoto = false
    @State private var fadingPhoto: UIImage?
    @State private var fadingOpacity = 0.0

    init(
        urls: [URL],
        currentIndex: Binding<Int>,
        autoAdvance: Bool = false,
        keepsRotatingAfterTouch: Bool = false,
        contentMode: ContentMode = .fill,
        accessibilityIdentifier: String = "photo-carousel",
        onTap: (() -> Void)? = nil,
        onDoubleTap: (() -> Void)? = nil,
        prioritizesSelectedPhoto: Bool = false,
        onPhotoDisplay: (() -> Void)? = nil,
        showsPageDots: Bool = true,
        tapActionName: String = "Open",
        doubleTapActionName: String = "Open voting"
    ) {
        self.urls = urls
        self._currentIndex = currentIndex
        self.autoAdvance = autoAdvance
        self.keepsRotatingAfterTouch = keepsRotatingAfterTouch
        self.contentMode = contentMode
        self.accessibilityIdentifier = accessibilityIdentifier
        self.onTap = onTap
        self.onDoubleTap = onDoubleTap
        self.prioritizesSelectedPhoto = prioritizesSelectedPhoto
        self.onPhotoDisplay = onPhotoDisplay
        self.showsPageDots = showsPageDots
        self.tapActionName = tapActionName
        self.doubleTapActionName = doubleTapActionName
        _logic = State(initialValue: CarouselAutoAdvance(pageCount: urls.count, index: currentIndex.wrappedValue))
    }

    private static let holdDuration: TimeInterval = 0.4
    private static let transitionDuration: TimeInterval = 0.32
    private static let transitionSetupDelay: TimeInterval = 0.05
    /// Letterbox fill for `.fit`: the same photo, blurred and dimmed, instead of black bars.
    private static let backdropBlur: CGFloat = 28
    private static let backdropDim: Double = 0.25

    private var shouldRun: Bool {
        logic.shouldRun(enabled: autoAdvance, reduceMotion: reduceMotion,
                        isOnScreen: isOnScreen && isTabActive && scenePhase == .active,
                        assistiveTechActive: voiceOverEnabled || switchControlEnabled)
    }

    var body: some View {
        TabView(selection: pageBinding) {
            ForEach(Array(urls.enumerated()), id: \.offset) { offset, url in
                Group {
                    if shouldLoadPhoto(at: offset) {
                        page(url, index: offset)
                    } else {
                        Theme.muted
                    }
                }
                .tag(offset)
            }
        }
        .tabViewStyle(.page(indexDisplayMode: .never))
        .overlay {
            if let fadingPhoto {
                GeometryReader { proxy in
                    photo(Image(uiImage: fadingPhoto), in: proxy.size)
                        .background(Color.black)
                        .clipped()
                }
                // Fade the photo and its letterbox as a single layer.
                .compositingGroup()
                .opacity(fadingOpacity)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        }
        .overlay(alignment: .bottom) {
            if showsPageDots { PageDots(count: urls.count, index: logic.index).padding(.bottom, 10) }
        }
        // Only a tap, a horizontal swipe or a hold counts as interaction. A zero-distance
        // drag would fire on the touch-down of a vertical feed scroll and stop rotation.
        .simultaneousGesture(
            DragGesture(minimumDistance: CarouselAutoAdvance.swipeThreshold)
                .onChanged { if CarouselAutoAdvance.isHorizontalSwipe($0.translation) { stopForGood() } }
        )
        // With both handlers a single tap waits for the double tap to fail, so a double tap
        // never also fires the single-tap action. With one handler, taps fire at once.
        .simultaneousGesture(TapGesture().onEnded { stopForGood(); onTap?() },
                             including: distinguishesTaps ? .none : .all)
        .simultaneousGesture(TapGesture(count: 2).onEnded { stopForGood(); onDoubleTap?() },
                             including: onDoubleTap == nil || distinguishesTaps ? .none : .all)
        .simultaneousGesture(
            TapGesture(count: 2).onEnded { stopForGood(); onDoubleTap?() }
                .exclusively(before: TapGesture().onEnded { stopForGood(); onTap?() }),
            including: distinguishesTaps ? .all : .none
        )
        .simultaneousGesture(
            LongPressGesture(minimumDuration: Self.holdDuration, maximumDistance: CarouselAutoAdvance.swipeThreshold)
                .onEnded { _ in stopForGood() }
        )
        .onAppear { isOnScreen = true }
        .onDisappear { isOnScreen = false }
        // Leaving the screen, stopping, or replacing the photos cancels a pending transition.
        .task(id: shouldRun ? urls : []) { await runTimer() }
        .onChange(of: currentIndex) { _, newValue in
            if newValue != logic.index {
                fadingPhoto = nil
                logic = logic.moved(to: newValue)
            }
        }
        .onChange(of: urls.count) { _, newCount in
            logic = logic.resized(pageCount: newCount)
            if currentIndex != logic.index { currentIndex = logic.index }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityIdentifier(accessibilityIdentifier)
        .accessibilityLabel("Photos")
        .accessibilityActions {
            if let onTap, distinguishesTaps { Button(tapActionName, action: onTap) }
            if let onDoubleTap { Button(doubleTapActionName, action: onDoubleTap) }
        }
        .accessibilityValue(urls.isEmpty ? "" : "Photo \(logic.index + 1) of \(urls.count)")
        .accessibilityAdjustableAction { direction in
            stopForGood()
            switch direction {
            case .increment: setPage(logic.index + 1)
            case .decrement: setPage(logic.index - 1)
            @unknown default: break
            }
        }
    }

    private var distinguishesTaps: Bool { onTap != nil && onDoubleTap != nil }

    private var pageBinding: Binding<Int> {
        Binding(
            get: { logic.index },
            set: { newValue in
                // A page change we did not trigger from the timer is a user swipe.
                if newValue != logic.index { stopForGood() }
                setPage(newValue)
            }
        )
    }

    private func setPage(_ newIndex: Int) {
        guard urls.indices.contains(newIndex) else { return }
        fadingPhoto = nil
        logic = logic.moved(to: newIndex)
        currentIndex = newIndex
    }

    private func stopForGood() {
        guard !keepsRotatingAfterTouch, !logic.isStopped else { return }
        fadingPhoto = nil
        logic = logic.userInteracted()
    }

    private func runTimer() async {
        var delay = CarouselAutoAdvance.interval
        while shouldRun, !Task.isCancelled {
            try? await Task.sleep(for: .seconds(delay))
            guard shouldRun, !Task.isCancelled else { return }
            let index = logic.index
            let next = logic.advanced()
            delay = CarouselAutoAdvance.interval
            // Keep the current outfit visible until both images are decoded.
            // Holding the outgoing bitmap also prevents a loading flash during the fade.
            guard urls.indices.contains(index), urls.indices.contains(next.index), next.index != index,
                  let outgoing = ImageCache.shared.cachedImage(for: urls[index]),
                  await ImageCache.shared.image(for: urls[next.index]) != nil else { continue }
            guard shouldRun, !Task.isCancelled else { return }
            guard index == logic.index else { continue }
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                fadingPhoto = outgoing
                fadingOpacity = 1
                logic = next
                currentIndex = next.index
            }
            // Give SwiftUI a frame to place the old image before fading it out.
            try? await Task.sleep(for: .seconds(Self.transitionSetupDelay))
            guard shouldRun, !Task.isCancelled else { fadingPhoto = nil; return }
            withAnimation(.easeInOut(duration: Self.transitionDuration)) { fadingOpacity = 0 }
            try? await Task.sleep(for: .seconds(Self.transitionDuration))
            fadingPhoto = nil
            delay = max(0, CarouselAutoAdvance.interval - Self.transitionDuration - Self.transitionSetupDelay)
        }
    }

    private func shouldLoadPhoto(at index: Int) -> Bool {
        guard prioritizesSelectedPhoto else { return true }
        guard isTabActive, scenePhase == .active else { return false }
        let distance = abs(index - logic.index)
        // Wait for the selected photo before preloading its neighbors.
        return distance == 0 || (hasDisplayedPhoto && (distance == 1 || distance == urls.count - 1))
    }

    private func page(_ url: URL, index: Int) -> some View {
        Color.clear
            .overlay {
                GeometryReader { proxy in
                    CachedImage(url: url) { phase in
                        switch phase {
                        case .success(let image):
                            photo(image, in: proxy.size)
                                .onAppear {
                                    if index == logic.index {
                                        hasDisplayedPhoto = true
                                        onPhotoDisplay?()
                                    }
                                }
                        case .loading:
                            Theme.muted.overlay(ProgressView())
                        case .failure:
                            Theme.muted.overlay(
                                Image(systemName: "photo").foregroundStyle(Theme.mutedForeground)
                            )
                        }
                    }
                    .frame(width: proxy.size.width, height: proxy.size.height)
                    .clipped()
                }
            }
            .clipped()
            .accessibilityHidden(true)
    }

    /// With `.fit`, a photo whose shape differs from the frame would leave black bars.
    /// A blurred, dimmed copy filling the frame sits behind it instead, so the whole
    /// photo still shows and the frame reads as one image.
    private func photo(_ image: Image, in size: CGSize) -> some View {
        ZStack {
            if contentMode == .fit {
                image.resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(width: size.width, height: size.height)
                    .blur(radius: Self.backdropBlur, opaque: true)
                    .overlay(Color.black.opacity(Self.backdropDim))
                    .clipped()
                    .accessibilityHidden(true)
            }
            image.resizable()
                .aspectRatio(contentMode: contentMode)
                .frame(width: size.width, height: size.height)
        }
    }
}

/// Page dots drawn under a photo on the page background (feed posts, Instagram style):
/// the current page in the accent, the rest muted. Hidden for a single photo.
struct InlinePageDots: View {
    let count: Int
    let index: Int

    private static let size: CGFloat = 6

    var body: some View {
        if count > 1 {
            HStack(spacing: Spacing.xs) {
                ForEach(0..<count, id: \.self) { dot in
                    Circle()
                        .fill(dot == index ? Theme.accent : Theme.mutedForeground.opacity(0.45))
                        .frame(width: Self.size, height: Self.size)
                }
            }
            .motionSafeAnimation(Theme.quick, value: index)
            .accessibilityHidden(true)
        }
    }
}

private struct PageDots: View {
    let count: Int
    let index: Int

    var body: some View {
        if count > 1 {
            HStack(spacing: 6) {
                ForEach(0..<count, id: \.self) { dot in
                    Circle()
                        .fill(dot == index ? Color.white : Color.white.opacity(0.5))
                        .frame(width: 7, height: 7)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(.black.opacity(0.28), in: Capsule())
            .motionSafeAnimation(Theme.quick, value: index)
            .accessibilityHidden(true)
        }
    }
}

#Preview("PhotoCarousel") {
    struct Host: View {
        @State var index = 0
        var body: some View {
            PhotoCarousel(
                urls: (1...3).compactMap { URL(string: "https://picsum.photos/seed/clov\($0)/600/800") },
                currentIndex: $index,
                autoAdvance: true
            )
            .aspectRatio(3.0 / 4.0, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
            .padding()
        }
    }
    return Host()
}

import SwiftUI
import PhotosUI

struct PhotoSlotState: Identifiable {
    let id = UUID()
    var item: PhotosPickerItem?
    var image: UIImage?
    /// The uncropped photo, kept so the crop can be adjusted again.
    var original: UIImage?
    /// Crop rectangle in the original image's point coordinates.
    var cropRect: CGRect?
}

private struct CropRequest: Identifiable {
    let id = UUID()
    let image: UIImage
    let cropRect: CGRect?
}

enum FitCheckAudience: String, CaseIterable, Identifiable {
    case everyone = "public"
    case friends
    case group
    case onlyMe = "private"

    var id: String { rawValue }
    var title: String {
        switch self {
        case .everyone: "Everyone"
        case .friends: "Friends"
        case .group: "A group"
        case .onlyMe: "Only me"
        }
    }
    var symbol: String {
        switch self {
        case .everyone: "globe"
        case .friends: "person.2"
        case .group: "person.3"
        case .onlyMe: "lock"
        }
    }
    var description: String {
        switch self {
        case .everyone: "Anyone on CLO·V can see and vote."
        case .friends: "Only people you’ve accepted as friends can see and vote."
        case .group: "Only members of the selected group can see and vote."
        case .onlyMe: "Only you can see this Fit-Check. It won’t appear in feeds."
        }
    }
}

/// Not in the original CLAUDE.md scope; added on request.
enum VotingDuration: CaseIterable, Identifiable {
    case oneHour, sixHours, oneDay

    var id: Self { self }
    var label: String {
        switch self {
        case .oneHour: "1 hour"
        case .sixHours: "6 hours"
        case .oneDay: "24 hours"
        }
    }
    var seconds: TimeInterval {
        switch self {
        case .oneHour: 3600
        case .sixHours: 6 * 3600
        case .oneDay: 24 * 3600
        }
    }
}

struct PhotoSlotView: View {
    @Binding var state: PhotoSlotState
    let label: String

    @State private var pickError: String?
    @State private var cropRequest: CropRequest?

    private static let tileRadius: CGFloat = Theme.tileRadius
    private static let dashLength: CGFloat = 7

    var body: some View {
        VStack(spacing: 6) {
            picker
                .overlay(alignment: .topTrailing) { removeButton }
                .overlay(alignment: .bottomTrailing) { cropButton }
            if let pickError {
                Label(pickError, systemImage: "exclamationmark.circle.fill")
                    .font(Theme.caption)
                    .foregroundStyle(Theme.danger)
                    .multilineTextAlignment(.leading)
            }
        }
    }

    @ViewBuilder
    private var removeButton: some View {
        if state.image != nil {
            Button {
                state.image = nil
                state.original = nil
                state.cropRect = nil
                state.item = nil
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(Color.white)
                    .frame(width: 28, height: 28)
                    .background(Color.black.opacity(0.7), in: Circle())
                    .frame(width: Theme.minTapSize, height: Theme.minTapSize)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(2)
            .accessibilityLabel("Remove \(label)")
        }
    }

    @ViewBuilder
    private var cropButton: some View {
        if let source = state.original ?? state.image {
            Button { cropRequest = CropRequest(image: source, cropRect: state.cropRect) } label: {
                Image(systemName: "crop")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(Color.white)
                    .frame(width: 28, height: 28)
                    .background(Color.black.opacity(0.7), in: Circle())
                    .frame(width: Theme.minTapSize, height: Theme.minTapSize)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(2)
            .accessibilityLabel("Crop \(label)")
            .accessibilityHint("Choose which part of the photo to keep")
        }
    }

    private var picker: some View {
        PhotosPicker(selection: $state.item, matching: .images) {
            AspectFitTile(cornerRadius: Self.tileRadius, shadow: state.image != nil) {
                if let image = state.image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                        .background(Theme.muted)
                        .accessibilityHidden(true)
                } else {
                    emptyTile
                }
            }
        }
        .buttonStyle(TileButtonStyle())
        .accessibilityLabel(state.image == nil ? "Add \(label)" : "Change \(label)")
        .accessibilityHint(state.image == nil ? "Opens your photo library" : "Replaces the selected photo")
        .fullScreenCover(item: $cropRequest) { request in
            PhotoCropView(image: request.image, initialCrop: request.cropRect) {
                // Cancelled: keep whatever was there before.
                state.item = nil
                cropRequest = nil
            } onDone: { cropped, cropRect in
                state.original = request.image
                state.image = cropped
                state.cropRect = cropRect
                state.item = nil
                cropRequest = nil
            }
        }
        // Keyed on the pick, so choosing another photo cancels a load still in flight
        // and an older, slower photo can never land on top of the newer one.
        .task(id: state.item) { await loadPickedPhoto() }
    }

    private func loadPickedPhoto() async {
        guard let item = state.item else { return }
        pickError = nil
        do {
            let loaded = try await Self.prepared(item.loadImage())
            guard !Task.isCancelled else { return }
            state.original = loaded
            state.image = loaded
            state.cropRect = nil
            state.item = nil
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled else { return }
            Log.app.error("Photo pick failed: \(error.localizedDescription)")
            pickError = friendlyMessage(for: error, fallback: Self.pickFailure)
        }
    }

    private static let pickFailure = "We couldn’t read that photo. Please pick a different one."
    /// Longest side, in pixels, kept for a picked photo. Uploads go out at 1600, so this
    /// leaves room to crop while holding a fraction of a camera original in memory.
    static let pickedMaxDimension: CGFloat = 2048

    /// Shrinks and uprights a picked photo off the main thread. Resizing first means a
    /// camera original is redrawn once, at the smaller size; the redraw also applies the
    /// orientation, and the second step only touches photos that were already small.
    static func prepared(_ image: UIImage) async -> UIImage {
        await Task.detached(priority: .userInitiated) {
            image.resized(maxDimension: pickedMaxDimension).normalizedOrientation()
        }.value
    }

    private var emptyTile: some View {
        let shape = RoundedRectangle(cornerRadius: Self.tileRadius, style: .continuous)
        return VStack(spacing: 8) {
            Image(systemName: "plus")
                .font(.system(size: 22, weight: .bold))
                .foregroundStyle(Theme.accentForeground)
                .frame(width: 48, height: 48)
                .background(Theme.accent, in: Circle())
                .accessibilityHidden(true)
            Text(label)
                .font(Theme.label)
                .foregroundStyle(Theme.ink)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.muted, in: shape)
        .overlay(shape.strokeBorder(Theme.controlBorder, style: StrokeStyle(lineWidth: 1.5, dash: [Self.dashLength])))
    }
}

struct WardrobePickerView: View {
    @Environment(\.dismiss) private var dismiss
    let items: [WardrobeItem]
    let isLoading: Bool
    let errorMessage: String?
    let onSelect: (WardrobeItem) -> Void

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 12) {
                    if let errorMessage {
                        Text(errorMessage).font(Theme.font(.footnote)).foregroundStyle(Theme.danger)
                    }
                    grid
                }
                .padding(20)
            }
            .background(Theme.background)
            .overlay {
                if isLoading {
                    ProgressView("Loading photo…")
                        .padding(20)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: Theme.cardRadius))
                }
            }
            .navigationTitle("Choose from Wardrobe")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
    }

    private var grid: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 14) {
            ForEach(items) { item in
                Button { onSelect(item) } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        RemoteImage(url: item.imageUrl, label: Self.displayName(for: item))
                            .aspectRatio(3.0 / 4.0, contentMode: .fill)
                            .frame(maxWidth: .infinity)
                            .clipped()
                            .clipShape(RoundedRectangle(cornerRadius: Theme.controlRadius, style: .continuous))
                        Text(Self.displayName(for: item).uppercased())
                            .font(Theme.micro)
                            .lineLimit(1)
                    }
                    .foregroundStyle(Color.primary)
                }
                .buttonStyle(.plain)
                .disabled(isLoading)
            }
        }
    }

    private static func displayName(for item: WardrobeItem) -> String {
        if let name = item.name, !name.isEmpty { return name }
        return item.subcategory ?? item.category
    }
}

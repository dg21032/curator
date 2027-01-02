import CuratorCore
import Photos
import SwiftUI

/// A group of photos that Photos already has, or that Curator worked out from dates, places or faces.
struct Gallery: Identifiable, Hashable {
    enum Source: Hashable { case album(String), rated, ids([String]), person(String) }
    var id: String
    var title: String
    var count: Int
    var cover: String
    var source: Source
    /// When a trip was.
    var detail: String?
}

extension Library {
    private static var onlyPhotos: PHFetchOptions {
        let options = PHFetchOptions()
        options.predicate = NSPredicate(format: "mediaType == %d AND NOT ((mediaSubtypes & %d) != 0)", PHAssetMediaType.image.rawValue, PHAssetMediaSubtype.photoScreenshot.rawValue)
        return options
    }

    /// Kinds of photos that Photos sorts by itself, and the albums people made. Opens no pictures.
    static func galleries() -> (kinds: [Gallery], albums: [Gallery]) {
        func gallery(_ album: PHAssetCollection) -> Gallery? {
            let found = PHAsset.fetchAssets(in: album, options: onlyPhotos)
            guard found.count > 0, let cover = found.lastObject else { return nil }
            return Gallery(id: album.localIdentifier, title: album.localizedTitle ?? "Album", count: found.count, cover: cover.localIdentifier, source: .album(album.localIdentifier))
        }
        var kinds: [Gallery] = []
        for kind in [PHAssetCollectionSubtype.smartAlbumFavorites, .smartAlbumDepthEffect, .smartAlbumSelfPortraits, .smartAlbumRAW, .smartAlbumLongExposures, .smartAlbumPanoramas] {
            if let album = PHAssetCollection.fetchAssetCollections(with: .smartAlbum, subtype: kind, options: nil).firstObject, let g = gallery(album) { kinds.append(g) }
        }
        let rated = topRated()
        if let first = rated.first { kinds.insert(Gallery(id: "rated", title: "Top rated", count: rated.count, cover: first, source: .rated), at: min(1, kinds.count)) }
        var albums: [Gallery] = []
        for kind in [PHAssetCollectionSubtype.albumRegular, .albumCloudShared, .albumSyncedAlbum] {
            PHAssetCollection.fetchAssetCollections(with: .album, subtype: kind, options: nil).enumerateObjects { album, _, _ in
                if album.localizedTitle != albumName, let g = gallery(album) { albums.append(g) }
            }
        }
        return (kinds, albums)
    }

    /// Four and five stars, which iOS 27 added to Photos.
    private static func topRated() -> [String] {
        guard #available(iOS 27, *) else { return [] }
        return photos().filter { $0.rating.rawValue >= 4 }.map(\.localIdentifier)
    }

    static func ids(in source: Gallery.Source) -> [String] {
        switch source {
        case .ids(let ids): return ids
        case .rated: return topRated()
        case .person: return []
        case .album(let id):
            guard let album = PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [id], options: nil).firstObject else { return [] }
            let found = PHAsset.fetchAssets(in: album, options: onlyPhotos)
            return (0..<found.count).map { found.object(at: $0).localIdentifier }
        }
    }

    /// Worked out here from dates and places, because Apple doesn't share the trips in Photos. Nothing is looked up online.
    static func trips(_ spots: [String: Spot]) -> [Gallery] {
        let places = photos().compactMap { asset -> Place? in
            guard let date = asset.creationDate, let at = spots[asset.localIdentifier] else { return nil }
            return Place(id: asset.localIdentifier, date: date, latitude: Double(at.latitude), longitude: Double(at.longitude))
        }
        let style = DateIntervalFormatter()
        style.dateStyle = .medium
        style.timeStyle = .none
        return Trips.find(places).map { trip in
            let dates = style.string(from: trip.start, to: trip.end), name = Atlas.shared.name(for: trip.ids.compactMap { spots[$0] })
            return Gallery(id: "trip" + trip.id, title: name ?? dates, count: trip.ids.count, cover: trip.ids[trip.ids.count / 2], source: .ids(trip.ids), detail: name == nil ? nil : dates)
        }
    }

    /// Every country with a few photos, most first.
    static func countries(_ spots: [String: Spot], order: [String]) -> [Gallery] {
        Dictionary(grouping: order.filter { spots[$0] != nil }) { Atlas.shared.country(spots[$0]!) }
            .filter { $0.value.count >= 3 && !$0.key.isEmpty }
            .map { Gallery(id: "country" + $0.key, title: $0.key, count: $0.value.count, cover: $0.value[$0.value.count / 2], source: .ids($0.value)) }
            .sorted { ($0.count, $1.title) > ($1.count, $0.title) }
    }

    #if DEBUG
    /// Two albums and some favorites for tests and pictures.
    static func makeSampleAlbums() async {
        let options = PHFetchOptions()
        options.predicate = NSPredicate(format: "title = 'Studio'")
        guard PHAssetCollection.fetchAssetCollections(with: .album, subtype: .albumRegular, options: options).count == 0 else { return }
        let all = photos().filter { asset in PHAssetResource.assetResources(for: asset).first.map { $0.originalFilename.contains("-") } ?? false }
        func named(_ kind: String) -> [PHAsset] { all.filter { PHAssetResource.assetResources(for: $0)[0].originalFilename.contains(kind) } }
        let studio = named("wall") + named("mono"), evenings = named("gold") + named("night")
        try? await PHPhotoLibrary.shared().performChanges {
            PHAssetCollectionChangeRequest.creationRequestForAssetCollection(withTitle: "Studio").addAssets(studio as NSArray)
            PHAssetCollectionChangeRequest.creationRequestForAssetCollection(withTitle: "Evenings").addAssets(evenings as NSArray)
            for asset in all.enumerated().filter({ $0.offset % 4 == 0 }).map(\.element) { PHAssetChangeRequest(for: asset).isFavorite = true }
        }
    }
    #endif
}

extension Room {
    /// The same number of columns on each side of the fold, or `narrow` of them when there's no room for two sides.
    func columns(narrow: Int, perSide: Int, spacing: CGFloat, margin: CGFloat) -> [GridItem] {
        guard isWide else { return Array(repeating: GridItem(.flexible(), spacing: spacing, alignment: .top), count: narrow) }
        // The same width on both sides, so rows line up even when the fold isn't in the middle.
        let half = min(middle, width - middle) - Self.gap / 2 - margin, each = max(0, (half - spacing * CGFloat(perSide - 1)) / CGFloat(perSide))
        var all = Array(repeating: GridItem(.fixed(each), spacing: spacing, alignment: .top), count: perSide * 2)
        all[perSide - 1].spacing = Self.gap + 2 * max(0, max(middle, width - middle) - min(middle, width - middle)) * (middle < width / 2 ? 0 : 0.5)
        return all
    }
}

/// A button that never crosses the fold: in a wide page it's on the right, with the words on the left.
struct SplitBar<Words: View, Action: View>: View {
    let room: Room
    @ViewBuilder let words: Words
    @ViewBuilder let button: Action

    var body: some View {
        let layout = room.isWide ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 8))
        layout {
            if room.isWide { words.padding(.horizontal, 20).frame(width: room.middle, alignment: .leading) }
            button.padding(.horizontal, 20)
            if !room.isWide { words }
        }
        .font(.footnote).foregroundStyle(Color.quiet)
        .frame(minWidth: 0, maxWidth: .infinity) // never wider than the page
        .padding(.vertical, 10)
        .background(.bar)
    }
}

struct BrowseView: View {
    @Environment(AppModel.self) private var model
    @State private var kinds: [Gallery] = []
    @State private var albums: [Gallery] = []
    @State private var trips: [Gallery] = []
    @State private var countries: [Gallery] = []
    @State private var isLoaded = false
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .footnote) private var faceWidth = 84.0
    @State private var room = Room()
    private var people: People { .shared }

    var body: some View {
        @Bindable var model = model
        NavigationStack(path: $model.browsing) {
            ScrollView {
                VStack(alignment: .leading, spacing: 32) {
                    section("Favorites and kinds", kinds)
                    if People.isSupported { peopleSection }
                    section("Trips", trips)
                    section("Places", countries)
                    section("Albums", albums)
                    if isLoaded, kinds.isEmpty, trips.isEmpty, albums.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Nothing to browse yet").font(.wall)
                            Text("Favorites and albums you make in Photos show up here, and so do trips.").foregroundStyle(Color.quiet)
                        }
                        .padding(.horizontal, 20)
                        .frame(width: room.isWide ? room.middle : nil, alignment: .leading)
                    }
                }
                .padding(.vertical, 12)
            }
            .measures($room)
            .background(Color.paper)
            .navigationTitle("Browse")
            .navigationDestination(for: Gallery.self) { GalleryView(gallery: $0) }
        }
        .task(id: [model.scanner.total, model.scanner.spots.count]) { await load() }
    }

    private func load() async {
        let found = await Task.detached { Library.galleries() }.value
        (kinds, albums) = found
        isLoaded = true
        let spots = model.scanner.spots, order = model.scanner.order
        (trips, countries) = await Task.detached { (Library.trips(spots), Library.countries(spots, order: order)) }.value
        #if DEBUG
        if UserDefaults.standard.string(forKey: "show") == "gallery", model.browsing.isEmpty, let first = trips.first { model.browsing = [first] }
        #endif
    }

    @ViewBuilder
    private func section(_ title: String, _ galleries: [Gallery]) -> some View {
        if !galleries.isEmpty {
            VStack(alignment: .leading, spacing: 14) {
                Text(title).font(.wallSmall).accessibilityAddTraits(.isHeader)
                LazyVGrid(columns: room.columns(narrow: typeSize.isAccessibilitySize ? 1 : 2, perSide: typeSize.isAccessibilitySize ? 1 : 2, spacing: 12, margin: 20), alignment: .leading, spacing: 20) {
                    ForEach(galleries) { one in
                        NavigationLink(value: one) {
                            VStack(alignment: .leading, spacing: 2) {
                                Color.clear.aspectRatio(1, contentMode: .fit).overlay { Photo(id: one.cover, side: 500) }.clipped().padding(.bottom, 4).accessibilityHidden(true)
                                Text(one.title).font(.subheadline.weight(.medium)).lineLimit(2)
                                Text([one.detail, "\(one.count.formatted()) photos"].compactMap { $0 }.joined(separator: " · ")).font(.footnote).foregroundStyle(Color.quiet)
                            }
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("gallery")
                    }
                }
            }
            .padding(.horizontal, 20)
        }
    }

    private var peopleSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("People").font(.wallSmall).accessibilityAddTraits(.isHeader)
            if !people.isOn {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Curator can group your photos by who's in them. Faces are found and kept only on this iPhone. Apple doesn't share the names you gave in Photos, so you can add them here.")
                        .font(.subheadline).foregroundStyle(Color.quiet)
                    Button("Find people") { people.turnOn() }.buttonStyle(.bordered).fontWeight(.medium)
                }
                .frame(width: room.isWide ? max(0, room.middle - Room.gap / 2 - 20) : nil, alignment: .leading)
            } else {
                if people.isWorking, people.done < people.total {
                    Text("Looked for faces in \(people.done.formatted()) of \(people.total.formatted()) photos").font(.footnote).foregroundStyle(Color.quiet).monospacedDigit()
                } else if people.didFail {
                    Text("This iPhone couldn't group faces.").font(.subheadline).foregroundStyle(Color.quiet)
                } else if people.people.isEmpty {
                    Text(people.isWorking || model.scanner.isScanning ? "This starts once your photos have been looked at." : "Nobody is in 3 or more photos yet.").font(.subheadline).foregroundStyle(Color.quiet)
                }
                ScrollView(.horizontal) {
                    LazyHStack(alignment: .top, spacing: 14) {
                        ForEach(people.people.prefix(40)) { person in
                            NavigationLink(value: Gallery(id: "person" + person.id, title: person.name ?? "No name", count: person.photos.count, cover: person.cover, source: .person(person.id))) {
                                VStack(spacing: 6) {
                                    Face(person: person).frame(width: 76, height: 76).clipShape(.circle)
                                    Text(person.name ?? "Add name").font(.footnote).foregroundStyle(person.name == nil ? Color.quiet : Color.ink).lineLimit(1)
                                }
                                .frame(width: min(faceWidth, 150))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .scrollIndicators(.hidden)
                .scrollClipDisabled()
            }
        }
        .padding(.horizontal, 20)
    }
}

private struct Face: View {
    let person: Person
    @State private var image: UIImage?

    var body: some View {
        Circle().fill(Color.ink.opacity(0.1))
            .overlay { if let image { Image(uiImage: image).resizable().scaledToFill() } }
            .accessibilityHidden(true)
            .task(id: person.cover) {
                guard let asset = Library.asset(person.cover) else { return }
                if let small = await Library.quick(asset, side: 360) { show(small) }
                if let sharp = await Library.picture(asset, side: 1000) { show(sharp) }
            }
    }

    private func show(_ picture: UIImage) {
        guard let whole = picture.cgImage else { return }
        let w = CGFloat(whole.width), h = CGFloat(whole.height), b = person.bounds
        let side = min(max(b.width * w, b.height * h) * 1.7, min(w, h))
        let x = min(max(b.midX * w - side / 2, 0), w - side), y = min(max((1 - b.midY) * h - side / 2, 0), h - side)
        image = whole.cropping(to: CGRect(x: x, y: y, width: side, height: side)).map { UIImage(cgImage: $0) }
    }
}

/// One album, trip, kind or person, with a button to make a set from it.
struct GalleryView: View {
    @Environment(AppModel.self) private var model
    let gallery: Gallery
    @State private var ids: [String]?
    @State private var room = Room()
    @State private var isChoosing = false
    @State private var isNaming = false
    @State private var name = ""

    private var person: Person? {
        guard case .person(let id) = gallery.source else { return nil }
        return People.shared.people.first { $0.id == id }
    }
    private var title: String { person.map { $0.name ?? "No name" } ?? gallery.title }

    var body: some View {
        ScrollView {
            LazyVGrid(columns: room.columns(narrow: 3, perSide: 3, spacing: 2, margin: 0), alignment: .leading, spacing: 2) {
                ForEach(ids ?? [], id: \.self) { id in
                    Color.clear.aspectRatio(1, contentMode: .fit).overlay { Photo(id: id, side: 300) }.clipped()
                }
            }
            if ids?.isEmpty == true { ContentUnavailableView("No photos", systemImage: "photo") }
        }
        .measures($room)
        .background(Color.paper)
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let person {
                ToolbarItem(placement: .primaryAction) { Button(person.name == nil ? "Add name" : "Rename", systemImage: "pencil") { name = person.name ?? ""; isNaming = true } }
            }
        }
        .safeAreaInset(edge: .bottom) {
            SplitBar(room: room) {
                Text((ids?.count ?? .max) < SetBuilder.smallest ? "A set needs at least \(SetBuilder.smallest) photos." : "\((ids?.count ?? gallery.count).formatted()) photos")
            } button: {
                Button("Make a set from this") { isChoosing = true }
                    .buttonStyle(BigButton())
                    .disabled((ids?.count ?? 0) < SetBuilder.smallest)
                    .accessibilityIdentifier("makeFromThis")
            }
        }
        .sheet(isPresented: $isChoosing) { MakeSetView(lens: gallery.id.hasPrefix("trip") ? .story : .blend, from: title, source: ids ?? []) }
        .alert("Name this person", isPresented: $isNaming) {
            TextField("Name", text: $name)
            Button("Save") { if let person { People.shared.rename(person, to: name) } }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Only Curator uses this name. It isn't shared with Photos.") }
        .task {
            let source = gallery.source
            let found: [String]
            if let person { found = person.photos } else { found = await Task.detached { Library.ids(in: source) }.value }
            ids = found
            model.scanner.prioritize(found)
        }
    }
}

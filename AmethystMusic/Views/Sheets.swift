import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Create playlist (port of CreatePlaylistDialog)

struct CreatePlaylistSheet: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var isPublic = true

    var body: some View {
        CompatNavigation {
            Form {
                TextField(tr("playlist_name"), text: $name)
                Toggle(tr("public_playlist"), isOn: $isPublic)
            }
            .themedBackground(theme)
            .navigationTitle(tr("create_playlist"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(tr("close")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(tr("create")) {
                        model.createPlaylist(name.trimmingCharacters(in: .whitespaces), isPublic: isPublic)
                        dismiss()
                    }
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
        .mediumSheet()
    }
}

// MARK: - Add to playlist (port of AddToPlaylistDialog)

struct AddToPlaylistSheet: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss
    let track: Track

    var body: some View {
        CompatNavigation {
            List {
                if model.playlists.isEmpty {
                    Text(tr("no_playlists_available")).foregroundStyle(theme.textMuted)
                }
                ForEach(model.playlists) { playlist in
                    Button {
                        model.addToPlaylist(playlist, track)
                        dismiss()
                    } label: {
                        HStack(spacing: 12) {
                            PlaylistMosaic(covers: model.playlistCovers(playlist))
                                .frame(width: 44, height: 44)
                                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                            VStack(alignment: .leading) {
                                Text(playlist.name).foregroundStyle(theme.text)
                                Text(tr("tracks_count", playlist.songIds.count)).font(.caption).foregroundStyle(theme.textMuted)
                            }
                            Spacer()
                            if playlist.songIds.contains(track.id) {
                                Image(systemName: "checkmark").foregroundStyle(theme.accent)
                            }
                        }
                    }
                    .listRowBackground(theme.panel)
                }
            }
            .themedBackground(theme)
            .navigationTitle(tr("add_to_playlist"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(tr("close")) { dismiss() } } }
        }
        .mediumSheet(allowLarge: true)
    }
}

// MARK: - Add songs to a playlist (port of AddSongsToPlaylistDialog)

struct AddSongsSheet: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss
    let playlist: Playlist
    let existing: Set<Int>
    @State private var query = ""
    @State private var selected: Set<Int> = []

    var body: some View {
        let available = model.tracks.filter { !existing.contains($0.id) }
        let q = SearchText.prepareQuery(query)
        let shown = q.isEmpty ? available : available.filter {
            SearchText.matches($0.title, q) || SearchText.matches($0.artist, q) || SearchText.matches($0.genre, q)
        }
        CompatNavigation {
            List {
                if available.isEmpty {
                    Text(tr("no_songs_available_to_add")).foregroundStyle(theme.textMuted)
                }
                ForEach(shown) { track in
                    Button {
                        if selected.contains(track.id) { selected.remove(track.id) } else { selected.insert(track.id) }
                    } label: {
                        HStack(spacing: 12) {
                            CoverImage(url: model.coverUrl(track))
                                .frame(width: 44, height: 44)
                                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                            VStack(alignment: .leading) {
                                Text(track.title).foregroundStyle(theme.text).lineLimit(1)
                                Text(track.artist).font(.caption).foregroundStyle(theme.textMuted).lineLimit(1)
                            }
                            Spacer()
                            Image(systemName: selected.contains(track.id) ? "checkmark.circle.fill" : "circle")
                                .font(.title3)
                                .foregroundStyle(selected.contains(track.id) ? theme.accent : theme.textMuted)
                        }
                    }
                    .listRowBackground(Color.clear)
                }
            }
            .listStyle(.plain)
            .themedBackground(theme)
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: tr("search_placeholder"))
            .navigationTitle(tr("add_songs"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(tr("close")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(tr("add_song")) {
                        model.addTracksToPlaylist(playlist, available.filter { selected.contains($0.id) })
                        dismiss()
                    }
                    .disabled(selected.isEmpty)
                }
            }
        }
    }
}

// MARK: - Upload (port of UploadDialog in MainScreen.kt)

struct UploadSheet: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var artist = ""
    @State private var album = ""
    @State private var genre = Track.untaggedGenre
    @State private var music: (data: Data, name: String)?
    @State private var cover: (data: Data, name: String)?
    @State private var pickingMusic = false
    @State private var pickingCover = false

    var body: some View {
        CompatNavigation {
            Form {
                Section {
                    TextField(tr("label_title"), text: $title)
                    TextField(tr("label_artist"), text: $artist)
                    TextField(tr("label_album"), text: $album, prompt: Text(tr("optional")))
                    GenrePicker(genre: $genre)
                }
                Section {
                    Button { pickingMusic = true } label: {
                        KeyValueRow(tr("label_music"), value: music?.name ?? tr("no_file_selected"))
                    }
                    Button { pickingCover = true } label: {
                        KeyValueRow(tr("label_cover_art"), value: cover?.name ?? tr("optional"))
                    }
                }
            }
            .themedBackground(theme)
            .navigationTitle(tr("upload"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(tr("close")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(tr("upload")) {
                        guard let music else { return }
                        model.uploadTrack(title: title, artist: artist, genre: genre, album: album,
                                          music: music.data, musicName: music.name,
                                          cover: cover?.data, coverName: cover?.name)
                        dismiss()
                    }
                    .disabled(music == nil || title.isEmpty || artist.isEmpty)
                }
            }
            .fileImporter(isPresented: $pickingMusic, allowedContentTypes: [.audio]) { result in
                guard case .success(let url) = result else { return }
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                if let data = try? Data(contentsOf: url) {
                    music = (data, url.lastPathComponent)
                    if title.isEmpty { title = url.deletingPathExtension().lastPathComponent }
                }
            }
            .sheet(isPresented: $pickingCover) { CoverPhotoPicker { cover = ($0, "cover.jpg") }.ignoresSafeArea() }
        }
    }
}

// MARK: - Edit metadata (port of EditTrackDialog.kt, incl. the 5-step delete confirmation)

struct EditTrackSheet: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss
    let track: Track
    @State private var title = ""
    @State private var artist = ""
    @State private var album = ""
    @State private var genre = ""
    @State private var cover: (data: Data, name: String)?
    @State private var pickingCover = false
    @State private var deleteStep = 0

    private static let deleteSteps = 5

    var body: some View {
        CompatNavigation {
            Form {
                Section {
                    HStack {
                        Spacer()
                        CoverImage(url: model.coverUrl(track))
                            .frame(width: 120, height: 120)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        Spacer()
                    }
                    .listRowBackground(Color.clear)
                }
                Section {
                    TextField(tr("label_title"), text: $title)
                    TextField(tr("label_artist"), text: $artist)
                    TextField(tr("label_album"), text: $album, prompt: Text(tr("optional")))
                    GenrePicker(genre: $genre)
                    Button { pickingCover = true } label: {
                        KeyValueRow(tr("label_cover_art"), value: cover?.name ?? tr("keep_current"))
                    }
                }
                Section {
                    Button(tr("delete_track"), role: .destructive) { deleteStep = 1 }
                        .frame(maxWidth: .infinity)
                }
            }
            .themedBackground(theme)
            .navigationTitle(tr("edit_metadata"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(tr("close")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(tr("save_changes")) {
                        model.editTrack(track.id, title: title, artist: artist, genre: genre, album: album,
                                        cover: cover?.data, coverName: cover?.name)
                        dismiss()
                    }
                }
            }
            .alert(tr("delete_track"), isPresented: Binding(get: { deleteStep > 0 }, set: { if !$0 { deleteStep = 0 } })) {
                Button(tr("delete_track"), role: .destructive) {
                    if deleteStep < Self.deleteSteps {
                        let next = deleteStep + 1
                        deleteStep = 0
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { deleteStep = next }
                    } else {
                        deleteStep = 0
                        model.deleteTrack(track.id)
                        dismiss()
                    }
                }
                Button(tr("close"), role: .cancel) { deleteStep = 0 }
            } message: {
                Text(tr("delete_confirm_\(min(max(deleteStep, 1), Self.deleteSteps))"))
            }
            .sheet(isPresented: $pickingCover) { CoverPhotoPicker { cover = ($0, "cover.jpg") }.ignoresSafeArea() }
        }
        .onAppear {
            title = track.title
            artist = track.artist
            album = track.album ?? ""
            genre = track.genre
        }
    }
}

struct GenrePicker: View {
    @EnvironmentObject private var model: AppModel
    @Binding var genre: String

    var body: some View {
        let options = model.allGenres.isEmpty ? PurpleClient.defaultGenres : model.allGenres
        Picker(tr("label_genre"), selection: $genre) {
            ForEach(Array(Set(options + [genre])).sorted(), id: \.self) { g in
                Text(g == Track.untaggedGenre ? tr("genre_other") : g).tag(g)
            }
        }
    }
}

/// The system photo picker (PHPicker, iOS 14+). Photos are re-encoded to JPEG so HEIC images
/// upload in a format the PHP backend accepts.
struct CoverPhotoPicker: UIViewControllerRepresentable {
    let onPick: (Data) -> Void
    @Environment(\.dismiss) private var dismiss

    func makeUIViewController(context: Context) -> PHPickerViewController {
        var config = PHPickerConfiguration()
        config.filter = .images
        config.selectionLimit = 1
        let picker = PHPickerViewController(configuration: config)
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: PHPickerViewController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, PHPickerViewControllerDelegate {
        let parent: CoverPhotoPicker
        init(_ parent: CoverPhotoPicker) { self.parent = parent }

        func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
            parent.dismiss()
            guard let provider = results.first?.itemProvider,
                  provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) else { return }
            let onPick = parent.onPick
            provider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { data, _ in
                guard let data else { return }
                let jpeg = UIImage(data: data)?.jpegData(compressionQuality: 0.9) ?? data
                DispatchQueue.main.async { onPick(jpeg) }
            }
        }
    }
}

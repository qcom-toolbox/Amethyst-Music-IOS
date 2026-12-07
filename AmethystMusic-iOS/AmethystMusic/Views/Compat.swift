import SwiftUI

// Back-ports for iOS 15. Every helper uses the modern API when the running iOS has it, and falls
// back to the closest older equivalent (or simply skips a purely cosmetic effect) when it doesn't.

// MARK: - Navigation

/// A navigation stack driven by an array of routes: NavigationStack on iOS 16+, a stack-style
/// NavigationView with chained hidden links on iOS 15.
struct RouteStack<Root: View>: View {
    @Binding var path: [Route]
    @ViewBuilder let root: () -> Root

    var body: some View {
        if #available(iOS 16.0, *) {
            NavigationStack(path: $path) {
                root().navigationDestination(for: Route.self) { RouteDestination(route: $0) }
            }
        } else {
            NavigationView {
                root().background(LegacyPushLink(path: $path, index: 0))
            }
            .navigationViewStyle(.stack)
        }
    }
}

/// One hidden NavigationLink per stack level; popping a level truncates the path.
private struct LegacyPushLink: View {
    @Binding var path: [Route]
    let index: Int

    var body: some View {
        NavigationLink(
            isActive: Binding(
                get: { path.count > index },
                set: { active in if !active && path.count > index { path = Array(path.prefix(index)) } }
            ),
            destination: {
                if index < path.count {
                    RouteDestination(route: path[index])
                        .background(LegacyPushLink(path: $path, index: index + 1))
                }
            },
            label: { EmptyView() }
        )
        .hidden()
    }
}

struct RouteDestination: View {
    let route: Route

    var body: some View {
        page
            // Pushed pages need the pre-iOS 26.1 mini player too, not just each tab's root.
            .safeAreaInset(edge: .bottom) { LegacyMiniPlayerInset() }
    }

    @ViewBuilder
    private var page: some View {
        switch route {
        case .artist(let name): ArtistView(name: name)
        case .album(let name): AlbumView(name: name)
        case .playlist(let id): PlaylistDetailView(playlistId: id)
        case .history: HistoryView()
        case .equalizer: EqualizerView()
        case .bulkDownload: BulkDownloadView()
        }
    }
}

/// A navigation container without programmatic routes (sheets, login screens).
struct CompatNavigation<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        if #available(iOS 16.0, *) {
            NavigationStack { content() }
        } else {
            NavigationView { content() }.navigationViewStyle(.stack)
        }
    }
}

/// A list row that pushes a route, drawn like a NavigationLink row.
struct RouteRow<Label: View>: View {
    @EnvironmentObject private var model: AppModel
    let route: Route
    @ViewBuilder let label: () -> Label

    var body: some View {
        Button { model.push(route) } label: {
            HStack {
                label()
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundColor(Color(.tertiaryLabel))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - View modifiers

extension View {
    /// `onChange(of:)` with the new value, without the iOS 17 deprecation.
    @ViewBuilder
    func onValueChange<V: Equatable>(of value: V, perform: @escaping (V) -> Void) -> some View {
        if #available(iOS 17.0, *) {
            onChange(of: value) { _, new in perform(new) }
        } else {
            onChange(of: value, perform: perform)
        }
    }

    /// Context menu with a custom preview on iOS 16+, a plain context menu on iOS 15.
    @ViewBuilder
    func contextMenuCompat<Menu: View, Preview: View>(@ViewBuilder menuItems: () -> Menu,
                                                      @ViewBuilder preview: () -> Preview) -> some View {
        if #available(iOS 16.0, *) {
            contextMenu(menuItems: menuItems, preview: preview)
        } else {
            contextMenu(menuItems: menuItems)
        }
    }

    /// Card-by-card snapping for horizontal shelves (iOS 17+); free scrolling before that.
    @ViewBuilder
    func viewAlignedScrolling() -> some View {
        if #available(iOS 17.0, *) {
            scrollTargetBehavior(.viewAligned)
        } else {
            self
        }
    }

    @ViewBuilder
    func scrollTargetLayoutCompat() -> some View {
        if #available(iOS 17.0, *) {
            scrollTargetLayout()
        } else {
            self
        }
    }

    /// Transparent navigation bar over hero headers (iOS 16+).
    @ViewBuilder
    func hiddenNavigationBarBackground() -> some View {
        if #available(iOS 16.0, *) {
            toolbarBackground(.hidden, for: .navigationBar)
        } else {
            self
        }
    }

    @ViewBuilder
    func hideScrollIndicators() -> some View {
        if #available(iOS 16.0, *) {
            scrollIndicators(.hidden)
        } else {
            self
        }
    }

    /// Hides the default List/Form background so the theme shows through.
    @ViewBuilder
    func hideScrollContentBackground() -> some View {
        if #available(iOS 16.0, *) {
            scrollContentBackground(.hidden)
        } else {
            // iOS 15 lists are UITableViews; their background is cleared globally at launch.
            self
        }
    }

    /// Variable-colour animation on SF Symbols (iOS 17+).
    @ViewBuilder
    func variableColorEffect() -> some View {
        if #available(iOS 17.0, *) {
            symbolEffect(.variableColor.iterative.reversing, options: .repeating)
        } else {
            self
        }
    }

    /// Animated symbol swap (play ⇄ pause) on iOS 17+.
    @ViewBuilder
    func replaceSymbolTransition() -> some View {
        if #available(iOS 17.0, *) {
            contentTransition(.symbolEffect(.replace))
        } else {
            self
        }
    }

    /// Sheet heights on iOS 16+; full-height sheets on iOS 15.
    @ViewBuilder
    func mediumSheet(allowLarge: Bool = false) -> some View {
        if #available(iOS 16.0, *) {
            presentationDetents(allowLarge ? [.medium, .large] : [.medium])
        } else {
            self
        }
    }
}

/// `Task.sleep(for:)` needs iOS 16.
func sleep(seconds: Double) async throws {
    try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
}

extension View {
    /// Keeps the filter menu open while toggling several options (iOS 16.4+).
    @ViewBuilder
    func keepMenuOpenOnSelection() -> some View {
        if #available(iOS 16.4, *) {
            menuActionDismissBehavior(.disabled)
        } else {
            self
        }
    }

    @ViewBuilder
    func visibleDragIndicator() -> some View {
        if #available(iOS 16.0, *) {
            presentationDragIndicator(.visible)
        } else {
            self
        }
    }
}

/// `LabeledContent` (iOS 16) for simple title/value rows.
struct KeyValueRow: View {
    let title: String
    let value: String

    init(_ title: String, value: String) {
        self.title = title
        self.value = value
    }

    var body: some View {
        HStack {
            Text(title)
            Spacer()
            Text(value).foregroundColor(.secondary).multilineTextAlignment(.trailing)
        }
    }
}

/// `ContentUnavailableView` (iOS 17) look-alike.
struct EmptyStateView: View {
    let title: String
    let systemImage: String

    var body: some View {
        if #available(iOS 17.0, *) {
            ContentUnavailableView(title, systemImage: systemImage)
        } else {
            VStack(spacing: 12) {
                Image(systemName: systemImage).font(.system(size: 44)).foregroundColor(.secondary)
                Text(title).font(.title3.weight(.semibold))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

/// Wrapping chips: a true flow layout on iOS 16+, an adaptive grid on iOS 15.
struct ChipFlow<Content: View>: View {
    var spacing: CGFloat = 8
    @ViewBuilder let content: () -> Content

    var body: some View {
        if #available(iOS 16.0, *) {
            FlowLayout(spacing: spacing) { content() }
        } else {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: spacing, alignment: .leading)],
                      alignment: .leading, spacing: spacing) { content() }
        }
    }
}

/// SF Symbols added after iOS 15 render as nothing there (the Library tab had no icon).
/// Returns `name` when this OS has it, otherwise an older look-alike.
enum SFSymbol {
    private static var cache: [String: Bool] = [:]

    static func compat(_ name: String, fallback: String) -> String {
        if let known = cache[name] { return known ? name : fallback }
        let exists = UIImage(systemName: name) != nil
        cache[name] = exists
        return exists ? name : fallback
    }
}

import SwiftUI

struct RootView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        let theme = model.theme
        Group {
            switch model.screen {
            case .launching: LaunchView().transition(.opacity)
            case .setup: ServerSetupView().transition(.opacity)
            case .login: LoginView().transition(.opacity)
            case .main: MainTabView().transition(.opacity.combined(with: .scale(scale: 0.98)))
            }
        }
        .id(model.language) // re-render every string when the in-app language changes
        .environment(\.theme, theme)
        .tint(theme.accent)
        .preferredColorScheme(theme.isLight ? .light : .dark)
        .animation(.easeInOut(duration: 0.25), value: model.screen)
        .onValueChange(of: scenePhase) { phase in
            model.setAppInForeground(phase == .active)
        }
    }
}

// MARK: - Launch (automatic sign-in)

/// Shown while saved credentials sign in: the site name over the theme background with a
/// gently breathing logo, then a crossfade into the app (or to the login form if it fails).
struct LaunchView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.theme) private var theme
    @State private var breathe = false
    @State private var showHint = false

    var body: some View {
        ZStack {
            LinearGradient(colors: [theme.gradientTop, theme.background], startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
            VStack(spacing: 18) {
                Image(systemName: "music.note.house.fill")
                    .font(.system(size: 64, weight: .semibold))
                    .foregroundStyle(theme.accent)
                    .scaleEffect(breathe ? 1.0 : 0.92)
                    .opacity(breathe ? 1 : 0.75)
                    .animation(.easeInOut(duration: 1.1).repeatForever(autoreverses: true), value: breathe)
                VStack(spacing: 4) {
                    Text(model.siteName.isEmpty ? tr("app_name") : model.siteName)
                        .font(.title.weight(.heavy))
                        .foregroundStyle(theme.text)
                    Text(model.serverUrl)
                        .font(.footnote)
                        .foregroundStyle(theme.textMuted)
                        .lineLimit(1)
                }
                // Only mention signing in if it takes a moment; a fast login just fades through.
                HStack(spacing: 8) {
                    ProgressView().tint(theme.textMuted)
                    Text(tr("auto_login")).font(.footnote).foregroundStyle(theme.textMuted)
                }
                .opacity(showHint ? 1 : 0)
                .animation(.easeIn(duration: 0.3), value: showHint)
            }
            .padding(32)
        }
        .onAppear {
            breathe = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { showHint = true }
        }
    }
}

// MARK: - Server setup (port of ServerSetupScreen.kt)

struct ServerSetupView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.theme) private var theme
    @State private var url = ""

    var body: some View {
        CompatNavigation {
            Form {
                Section {
                    VStack(spacing: 12) {
                        Image(systemName: "music.note.house.fill")
                            .font(.system(size: 56))
                            .foregroundStyle(theme.accent)
                        Text(tr("app_name")).font(.largeTitle.weight(.heavy)).foregroundStyle(theme.accent)
                        Text(tr("connect_server")).font(.subheadline).foregroundStyle(theme.textMuted).multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .listRowBackground(Color.clear)
                }
                Section {
                    TextField(tr("server_example"), text: $url)
                        .keyboardType(.URL)
                        .textContentType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.go)
                        .onSubmit { connect() }
                } header: {
                    Text(tr("server_url"))
                } footer: {
                    Text("Ex. \(tr("server_example"))")
                }
                .listRowBackground(theme.panel)
                if let error = model.error {
                    Section { Text(error).foregroundStyle(.red) }.listRowBackground(theme.panel)
                }
                Section {
                    Button(action: connect) {
                        HStack {
                            Spacer()
                            if model.isLoading { ProgressView() } else { Text(tr("connect")).bold() }
                            Spacer()
                        }
                    }
                    .disabled(url.trimmingCharacters(in: .whitespaces).isEmpty || model.isLoading)
                }
                .listRowBackground(theme.panel)
                Section {
                    Link(tr("no_server_create_own"), destination: URL(string: "https://github.com/qcom-toolbox/Amethyst-Music")!)
                        .font(.footnote)
                        .frame(maxWidth: .infinity)
                }
                .listRowBackground(Color.clear)
            }
            .themedBackground(theme)
        }
        .onAppear { if url.isEmpty { url = model.serverUrl } }
    }

    private func connect() {
        guard !url.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        model.saveServer(url)
    }
}

// MARK: - Login (port of LoginScreen.kt)

struct LoginView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.theme) private var theme
    @State private var username = ""
    @State private var password = ""

    var body: some View {
        CompatNavigation {
            Form {
                Section {
                    VStack(spacing: 8) {
                        Text(model.siteName).font(.largeTitle.weight(.heavy)).foregroundStyle(theme.accent)
                        Text(model.serverUrl).font(.footnote).foregroundStyle(theme.textMuted).lineLimit(1)
                        if model.isLoading {
                            HStack(spacing: 8) {
                                ProgressView()
                                Text(password.isEmpty ? tr("auto_login") : tr("logging_in"))
                                    .font(.footnote).foregroundStyle(theme.textMuted)
                            }
                            .padding(.top, 4)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .listRowBackground(Color.clear)
                }
                Section(tr("login_required")) {
                    TextField(tr("username"), text: $username)
                        .textContentType(.username)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    SecureField(tr("password"), text: $password)
                        .textContentType(.password)
                        .submitLabel(.go)
                        .onSubmit { model.login(username, password) }
                }
                .listRowBackground(theme.panel)
                if let error = model.error {
                    Section { Text(error).foregroundStyle(.red) }.listRowBackground(theme.panel)
                }
                Section {
                    Button {
                        model.login(username, password)
                    } label: {
                        Text(tr("login")).bold().frame(maxWidth: .infinity)
                    }
                    .disabled(model.isLoading || username.isEmpty || password.isEmpty)
                    Button {
                        model.register(username, password)
                    } label: {
                        Text(tr("create_account")).frame(maxWidth: .infinity)
                    }
                    .disabled(model.isLoading || username.isEmpty || password.isEmpty)
                    if model.hasOfflineLibrary {
                        Button {
                            model.openOfflineLibrary()
                        } label: {
                            Label(tr("listen_offline"), systemImage: "arrow.down.circle").frame(maxWidth: .infinity)
                        }
                    }
                }
                .listRowBackground(theme.panel)
                Section {
                    Button(tr("change_server")) { model.changeServer() }
                        .foregroundStyle(theme.textMuted)
                        .frame(maxWidth: .infinity)
                    Link(tr("rgpd_link_label"), destination: privacyURL)
                        .font(.footnote)
                        .foregroundStyle(theme.textMuted)
                        .frame(maxWidth: .infinity)
                }
                .listRowBackground(Color.clear)
            }
            .themedBackground(theme)
        }
        .onAppear { username = model.prefs.savedUsername ?? "" }
    }

    private var privacyURL: URL {
        let file = model.currentLangCode == "en" ? "PRIVACY.md" : "RGPD.md"
        return URL(string: "https://github.com/qcom-toolbox/Amethyst-Music/blob/main/\(file)")!
    }
}

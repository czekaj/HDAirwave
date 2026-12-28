import SwiftUI
import HDAirwaveCore

/// The main window. The toolbar says where you are, and everything about the
/// picture is on the picture. The toolbar is the system's own, so it follows each
/// macOS design, and what floats over the content is Liquid Glass.
struct ContentView: View {
    @ObservedObject var model: AppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var now = Date()

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background { light.ignoresSafeArea() }
            .ignoresSafeArea(.container, edges: model.isFullScreen ? .all : [])
            .toolbar {
                if !model.channels.isEmpty {
                    if model.screen == .watch {
                        ToolbarItem(placement: .navigation) {
                            Button { model.sidebarVisible.toggle() } label: { Label("Channel List", systemImage: "sidebar.left") }
                                .help(model.sidebarVisible ? "Hide the channel list (⌘0)" : "Show the channel list (⌘0)")
                        }
                    }
                    ToolbarItem(placement: .principal) {
                        Picker("Screen", selection: $model.screen) {
                            ForEach(Screen.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                        }.pickerStyle(.segmented).labelsHidden().frame(width: 270)
                    }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button { model.showingSettings = true } label: { Label("Settings", systemImage: "gearshape") }.help("Settings (⌘,)")
                }
            }
            .toolbar(model.isFullScreen ? .hidden : .visible, for: .windowToolbar)
            .toolbarBackground(.hidden, for: .windowToolbar)
            .foregroundStyle(.white).tint(.white).preferredColorScheme(.dark)
            .frame(minWidth: 940, minHeight: 600)
            .sheet(isPresented: $model.showingSettings) { SettingsView(model: model) }
            .background(WindowReader(model: model))
            .task {
                // Ticks as each minute begins. A timer stored in this view would start over with every change on screen.
                while !Task.isCancelled {
                    now = Date(); model.guide.refreshIfNeeded(at: now)
                    try? await Task.sleep(for: .seconds(60.05 - now.timeIntervalSince1970.truncatingRemainder(dividingBy: 60)))
                }
            }
            .onChange(of: model.selectedChannel?.id) { now = Date() }
    }

    @ViewBuilder private var content: some View {
        if model.channels.isEmpty {
            ConnectView(model: model)
        } else if model.screen == .watch || model.isFullScreen {
            HStack(spacing: 0) {
                if model.sidebarVisible, !model.isFullScreen {
                    // As tall as the window: the window's buttons sit in its top corner.
                    ChannelList(model: model, now: now).padding(8)
                        .ignoresSafeArea(.container, edges: .top)
                        .transition(.move(edge: .leading).combined(with: .opacity))
                }
                WatchView(model: model, now: now)
            }.animation(reduceMotion ? nil : .snappy(duration: 0.25), value: model.sidebarVisible)
        } else {
            Group {
                if model.screen == .guide { GuideView(model: model, now: now) } else { OnNowView(model: model, now: now) }
            }.safeAreaInset(edge: .bottom, spacing: 0) {
                // Floats over the list, which scrolls on beneath it.
                if let channel = model.selectedChannel, model.player.state.isActive {
                    NowPlayingBar(model: model, channel: channel, now: now)
                }
            }
        }
    }

    @ViewBuilder private var light: some View {
        if model.isFullScreen { Color.black } else {
            RoomLight(channel: model.selectedChannel, artwork: model.selectedChannel.flatMap { model.guide.nowAndNext($0, at: now).now?.artworkURL },
                      dimmed: model.screen != .watch && !model.channels.isEmpty)
        }
    }
}

/// The first screen, until a tuner is connected.
private struct ConnectView: View {
    @ObservedObject var model: AppModel
    var body: some View {
        VStack(spacing: 0) {
            HDAirwaveMark(size: 76).padding(.bottom, 26)
            Text("Connect your HDHomeRun").font(Theme.display(30))
            Text("Enter your tuner's address to load your channels.")
                .font(.system(size: 14)).foregroundStyle(Theme.secondary).padding(.top, 10).padding(.bottom, 28)
            HStack(spacing: 10) {
                TextField("Tuner address", text: $model.address).textFieldStyle(.plain)
                    .font(.system(size: 14)).accessibilityLabel("Tuner IP address or hostname").onSubmit { model.connect() }
                    .padding(.horizontal, 18).frame(height: 40).background(Theme.fillStrong, in: Capsule())
                Button(model.connecting ? "Connecting…" : "Connect") { model.connect() }
                    .buttonStyle(PrimaryButtonStyle()).disabled(model.connecting)
            }.frame(maxWidth: 420)
            VStack(spacing: 10) {
                if let error = model.connectionError {
                    Label(error, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Theme.warning)
                }
                if let error = model.player.engineError {
                    Text("HDAirwave needs VLC 3 to play video. Choose it in Settings.").foregroundStyle(Theme.secondary).help(error)
                }
            }.font(.system(size: 13)).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 420, minHeight: 60, alignment: .top).padding(.top, 18)
        }.padding(30).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

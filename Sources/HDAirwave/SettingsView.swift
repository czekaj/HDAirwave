import SwiftUI
import HDAirwaveCore

struct SettingsView: View {
    @ObservedObject var model: AppModel
    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            HStack(spacing: 12) {
                HDAirwaveMark(size: 38)
                Text("Settings").font(.system(size: 21, weight: .medium)).tracking(-0.6)
                Spacer()
                IconButton(symbol: "xmark", help: "Close settings") { model.showingSettings = false }
            }
            VStack(alignment: .leading, spacing: 12) {
                sectionLabel("TUNER")
                Text("IP address or hostname").font(.system(size: 12))
                HStack(spacing: 10) {
                    TextField(TunerClient.defaultAddress, text: $model.address).textFieldStyle(.roundedBorder)
                        .font(.system(size: 12, design: .monospaced)).onSubmit { model.connect() }
                        .accessibilityLabel("Tuner address")
                    Button(model.connecting ? "Connecting…" : "Connect") { model.connect() }
                        .buttonStyle(.borderedProminent).tint(Theme.accent).foregroundStyle(Theme.background)
                        .disabled(model.connecting || model.isDemo)
                }
                if let error = model.connectionError {
                    Text(error).font(.system(size: 11)).foregroundStyle(Color(hex: 0xF3BC9B)).fixedSize(horizontal: false, vertical: true)
                }
                if let device = model.device, !model.isDemo {
                    HStack {
                        Label(device.name, systemImage: "checkmark.circle.fill").foregroundStyle(Theme.accent)
                        Spacer()
                        Text([device.model, device.tunerCount.map { "\($0) tuners" }].compactMap { $0 }.joined(separator: " · ")).foregroundStyle(Theme.muted)
                    }.font(.system(size: 11))
                }
            }
            Divider().overlay(Theme.line)
            VStack(alignment: .leading, spacing: 12) {
                sectionLabel("PROGRAM GUIDE")
                Toggle("Show program guide and channel logos", isOn: Binding(get: { model.guide.enabled }, set: { model.guide.enabled = $0 }))
                    .font(.system(size: 12)).tint(Theme.accent)
                Text("Listings and channel logos come from SiliconDust's online guide service, which identifies your tuner to provide them.")
                    .font(.system(size: 11)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                HStack {
                    if model.guide.loading {
                        ProgressView().controlSize(.small)
                        Text("Loading listings…").font(.system(size: 11)).foregroundStyle(Theme.muted)
                    } else if let guide = model.guide.guide {
                        Text("Listings for \(guide.channels.count) channels · updated \(guide.loadedAt.formatted(date: .omitted, time: .shortened))")
                            .font(.system(size: 11)).foregroundStyle(Theme.accent)
                    } else {
                        Text("Loads when your tuner connects.").font(.system(size: 11)).foregroundStyle(Theme.muted)
                    }
                    Spacer()
                    Button("Refresh guide") { model.guide.refresh() }.font(.system(size: 11))
                        .disabled(!model.connected || !model.guide.enabled || model.guide.loading)
                }
                if let error = model.guide.error {
                    Text(error).font(.system(size: 11)).foregroundStyle(Color(hex: 0xF3BC9B)).fixedSize(horizontal: false, vertical: true)
                }
            }
            Divider().overlay(Theme.line)
            VStack(alignment: .leading, spacing: 14) {
                sectionLabel("PLAYBACK")
                HStack {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("Buffering").font(.system(size: 12))
                        Text("More buffering smooths an uneven network connection and adds a short delay.").font(.system(size: 10)).foregroundStyle(Theme.muted)
                    }
                    Spacer()
                    Picker("Buffering", selection: $model.buffering) {
                        Text("Low delay · 250 ms").tag(250)
                        Text("Balanced · 500 ms").tag(500)
                        Text("Smooth · 1 sec").tag(1000)
                        Text("Smoothest · 1.5 sec").tag(1500)
                    }.labelsHidden().frame(width: 170)
                }
                Text("Takes effect the next time you change channels.").font(.system(size: 10)).foregroundStyle(Theme.muted)
                HStack {
                    Label(model.player.ready ? "Playing video with VLC" : "VLC not found",
                          systemImage: model.player.ready ? "checkmark.circle" : "exclamationmark.circle")
                        .font(.system(size: 11)).foregroundStyle(model.player.ready ? Theme.accent : Theme.muted)
                    Spacer()
                    if !model.player.ready {
                        Button("Choose VLC…") { model.player.chooseVLC() }.font(.system(size: 11))
                    }
                }
            }
            Divider().overlay(Theme.line)
            HStack {
                VStack(alignment: .leading, spacing: 5) {
                    Text("Recently watched").font(.system(size: 12))
                    Text("Favorites and recently watched channels are saved on this Mac.").font(.system(size: 10)).foregroundStyle(Theme.muted)
                }
                Spacer()
                Button("Clear recently watched") { model.clearRecent() }.font(.system(size: 11))
            }
            HStack {
                Text("HDAirwave \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev")").font(.system(size: 10)).foregroundStyle(Theme.muted)
                Spacer()
            }.padding(.top, 7)
        }.padding(30).frame(width: 540).background(Theme.sidebar).foregroundStyle(.white).preferredColorScheme(.dark)
    }
    private func sectionLabel(_ title: String) -> some View {
        Text(title).font(.system(size: 9, weight: .semibold)).tracking(1.5).foregroundStyle(Theme.muted)
    }
}

import SwiftUI

struct SettingsView: View {
    @ObservedObject var model: AppModel
    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            HStack(spacing: 12) {
                AirwaveMark(size: 38)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Make yourself at home.").font(.system(size: 21, weight: .medium)).tracking(-0.6)
                    Text("Airwave settings").font(.system(size: 11)).foregroundStyle(Theme.muted)
                }
                Spacer()
                IconButton(symbol: "xmark", help: "Close settings") { model.showingSettings = false }
            }
            VStack(alignment: .leading, spacing: 12) {
                sectionLabel("YOUR TUNER")
                Text("IP address or hostname").font(.system(size: 12))
                HStack(spacing: 10) {
                    TextField("192.168.1.140", text: $model.address).textFieldStyle(.roundedBorder)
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
            VStack(alignment: .leading, spacing: 14) {
                sectionLabel("PLAYBACK")
                HStack {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("Stream buffer").font(.system(size: 12))
                        Text("A larger buffer can smooth an uneven connection.").font(.system(size: 10)).foregroundStyle(Theme.muted)
                    }
                    Spacer()
                    Picker("Stream buffer", selection: $model.buffering) {
                        Text("Fast · 250 ms").tag(250)
                        Text("Balanced · 500 ms").tag(500)
                        Text("Smooth · 1 sec").tag(1000)
                        Text("Extra · 1.5 sec").tag(1500)
                    }.labelsHidden().frame(width: 170)
                }
                Text("Applies when you next tune a channel.").font(.system(size: 10)).foregroundStyle(Theme.muted)
                HStack {
                    Label(model.player.ready ? "VLC playback engine ready" : "Playback engine unavailable",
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
                    Text("Watch history").font(.system(size: 12))
                    Text("Favorites and recent channels are saved on this Mac.").font(.system(size: 10)).foregroundStyle(Theme.muted)
                }
                Spacer()
                Button("Clear recent channels") { model.clearRecent() }.font(.system(size: 11))
            }
            HStack {
                Text("AIRWAVE  /  1.0").font(.system(size: 9, weight: .medium, design: .monospaced)).tracking(1).foregroundStyle(Theme.muted)
                Spacer()
                Text("Built for the lean-back moments.").font(.system(size: 10)).foregroundStyle(Theme.muted)
            }.padding(.top, 7)
        }.padding(30).frame(width: 540).background(Theme.sidebar).foregroundStyle(.white).preferredColorScheme(.dark)
    }
    private func sectionLabel(_ title: String) -> some View {
        Text(title).font(.system(size: 9, weight: .semibold)).tracking(1.5).foregroundStyle(Theme.muted)
    }
}

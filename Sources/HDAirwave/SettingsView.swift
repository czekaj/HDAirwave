import SwiftUI
import HDAirwaveCore

struct SettingsView: View {
    @ObservedObject var model: AppModel
    var body: some View {
        VStack(spacing: 0) {
            Form {
                tuner
                guide
                playback
                Section("Channels") {
                    LabeledContent {
                        Button("Clear") { model.clearRecent() }
                    } label: {
                        Text("Recently watched")
                        Text("Favorites and recently watched channels are saved on this Mac.")
                    }
                }
            }.formStyle(.grouped).scrollContentBackground(.hidden)
            HStack {
                Text("HDAirwave \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev")")
                    .font(.system(size: 12)).foregroundStyle(.secondary)
                Spacer()
                Button("Done") { model.showingSettings = false }.keyboardShortcut(.cancelAction).controlSize(.large)
            }.padding(.horizontal, 22).padding(.vertical, 16)
        }.frame(width: 540, height: 640).tint(nil).foregroundStyle(Color.primary).preferredColorScheme(.dark)
    }

    private var tuner: some View {
        Section("Tuner") {
            HStack {
                TextField("Address", text: $model.address, prompt: Text(TunerClient.defaultAddress))
                    .onSubmit { model.connect() }.accessibilityLabel("Tuner IP address or hostname")
                Button(model.connecting ? "Connecting…" : "Connect") { model.connect() }.disabled(model.connecting || model.isDemo)
            }
            if let error = model.connectionError { problem(error) }
            if let device = model.device, !model.isDemo {
                LabeledContent(device.name, value: [device.model, device.tunerCount.map { "\($0) tuners" }].compactMap { $0 }.joined(separator: ", "))
            }
        }
    }

    private var guide: some View {
        Section("Program guide") {
            Toggle(isOn: Binding(get: { model.guide.enabled }, set: { model.guide.enabled = $0 })) {
                Text("Show program guide and channel logos")
                Text("Listings and pictures come from SiliconDust's online guide service, which identifies your tuner to provide them.")
            }
            LabeledContent {
                if model.guide.loading { ProgressView().controlSize(.small) }
                Button("Refresh") { model.guide.refresh() }.disabled(!model.connected || !model.guide.enabled || model.guide.loading)
            } label: {
                Text("Listings")
                if let guide = model.guide.guide {
                    Text("\(guide.channels.count) channels, updated \(guide.loadedAt.formatted(date: .omitted, time: .shortened))")
                } else { Text(model.guide.loading ? "Loading…" : "Loads when your tuner connects.") }
            }
            if let error = model.guide.error { problem(error) }
        }
    }

    private var playback: some View {
        Section("Playback") {
            Picker(selection: $model.buffering) {
                Text("Low delay (250 ms)").tag(250)
                Text("Balanced (500 ms)").tag(500)
                Text("Smooth (1 second)").tag(1000)
                Text("Smoothest (1.5 seconds)").tag(1500)
            } label: {
                Text("Buffering")
                Text("More buffering smooths an uneven network connection and adds a short delay. Changes apply to the next channel you watch.")
            }
            LabeledContent("Video") {
                if model.player.ready { Text("Playing with VLC") }
                else { Text("VLC not found"); Button("Choose VLC…") { model.player.chooseVLC() } }
            }
        }
    }

    private func problem(_ text: String) -> some View {
        Label(text, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Theme.warning).fixedSize(horizontal: false, vertical: true)
    }
}

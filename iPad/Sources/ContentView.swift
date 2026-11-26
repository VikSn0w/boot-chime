import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @State private var engine = VMEngine.shared
    @State private var showControls = false
    @State private var pickingDisk = false
    /// The 128K's ROM uses the same file picker as the disks.
    @State private var pickingROM = false
    /// Which of the two opened the picker. The picker clears pickingROM as
    /// it closes, before it reports the file, so this is kept apart.
    @State private var importingROM = false
    @State private var confirmForceStop = false
    @State private var diskError: String?

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            switch engine.state {
            case .idle:
                SetupView(engine: engine, pickingDisk: $pickingDisk, pickingROM: $pickingROM, diskError: diskError)
            case .booting, .running, .paused:
                ScreenView(captureMouse: !showControls) { withAnimation { showControls.toggle() } }
                    .ignoresSafeArea()
                if engine.state == .booting {
                    ProgressView("Starting \(engine.machine.shortName)…").tint(.white).foregroundStyle(.white)
                }
                if showControls { controls }
            case .stopped(let error):
                StoppedView(error: error, name: engine.machine.shortName)
            }
        }
        .statusBarHidden()
        .persistentSystemOverlays(.hidden)
        .fileImporter(isPresented: Binding(get: { pickingDisk || pickingROM },
                                           set: { if !$0 { pickingDisk = false; pickingROM = false } }),
                      allowedContentTypes: [.data]) { result in
            do {
                if engine.machine == .mac128K && engine.state != .idle {
                    // Insert Floppy from the controls while the 128K runs.
                    try engine.insertFloppy(result.get())
                    withAnimation { showControls = false }
                } else if importingROM { try engine.chooseROM(result.get()) } else { try engine.chooseDisk(result.get()) }
                diskError = nil
            } catch {
                diskError = error.localizedDescription
            }
        }
        .onChange(of: pickingROM) { if pickingROM { importingROM = true } }
        .onChange(of: pickingDisk) { if pickingDisk { importingROM = false } }
        .confirmationDialog("Force Stop \(engine.machine.shortName)?", isPresented: $confirmForceStop, titleVisibility: .visible) {
            Button("Force Stop", role: .destructive) { engine.forceStop() }
        } message: {
            Text("Like pulling the plug: unsaved work is lost and the disk may need repair. Shut down from \(shutDownMenu) instead when you can.")
        }
    }

    private var controls: some View {
        VStack {
            HStack(spacing: 16) {
                Label(engine.state == .paused ? "Paused" : "\(engine.machine.shortName) is running", systemImage: "circle.fill")
                    .labelStyle(StatusLabelStyle(color: engine.state == .paused ? .orange : .green))
                Spacer()
                if engine.machine == .mac128K {
                    Button {
                        pickingDisk = true
                    } label: {
                        Label("Insert Floppy…", systemImage: "opticaldiscdrive")
                    }
                }
                Button("Force Stop…", role: .destructive) { confirmForceStop = true }
                Button {
                    withAnimation { showControls = false }
                } label: {
                    Label("Back to \(engine.machine.shortName)", systemImage: "cursorarrow.rays")
                }
                .buttonStyle(.borderedProminent)
            }
            .padding(14)
            .background(.regularMaterial, in: .rect(cornerRadius: 16))
            .padding()
            Spacer()
            Text("Two-finger tap on the screen shows or hides these controls. To unplug the SSD, shut \(engine.machine.shortName) down from \(shutDownMenu) first.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .padding(10)
                .background(.regularMaterial, in: .rect(cornerRadius: 12))
                .padding()
        }
        .transition(.opacity)
    }

    private var shutDownMenu: String {
        switch engine.machine {
        case .macOS9: "its Special menu"
        case .leopard: "its Apple menu"
        case .mac128K: "the Finder (eject its disk first; a 128K has no Shut Down)"
        }
    }
}

private struct StatusLabelStyle: LabelStyle {
    var color: Color
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 6) {
            configuration.icon.foregroundStyle(color).font(.system(size: 9))
            configuration.title.font(.headline)
        }
    }
}

private struct SetupView: View {
    var engine: VMEngine
    @Binding var pickingDisk: Bool
    @Binding var pickingROM: Bool
    var diskError: String?

    var body: some View {
        ScrollView {
            VStack(spacing: 28) {
                VStack(spacing: 10) {
                    Image("Icon").resizable().frame(width: 128, height: 128)
                    Text("Boot Chime").font(.largeTitle.bold())
                    Text(engine.machine.details)
                        .foregroundStyle(.secondary)
                    Picker("Machine", selection: Binding(get: { engine.machine }, set: { engine.machine = $0 })) {
                        ForEach(Machine.allCases) { Text($0.shortName).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 300)
                    .padding(.top, 6)
                }
                .padding(.top, 40)

                VStack(spacing: 0) {
                    if engine.machine == .mac128K {
                        // Mini vMac interprets the 68000: no JIT, no memory or screen settings.
                        step(done: engine.hasROM, title: "Macintosh 128K ROM",
                             detail: engine.romName ?? "Pick the 64 KB Macintosh 128K ROM (Mac128K.ROM on the SSD).",
                             action: ("Choose…", { pickingROM = true }))
                        Divider()
                        step(done: engine.hasDisk, title: "Floppy disk",
                             detail: engine.diskName ?? "Optional: a 400K System disk image (.dsk or .image). Without one the 128K asks for a disk.",
                             action: ("Choose…", { pickingDisk = true }))
                        if let diskError {
                            Text(diskError).foregroundStyle(.red).font(.footnote).padding(.bottom, 10)
                        }
                    } else {
                    step(done: engine.jitEnabled, title: "JIT enabled",
                         detail: engine.jitEnabled
                            ? "Ready."
                            : engine.jitRequestError
                                ?? "StikDebug turns it on, right here on the iPad. Then come back to Boot Chime (top-left corner).",
                         action: engine.jitEnabled ? nil : ("Enable JIT", { engine.requestJIT() }))
                    Divider()
                    step(done: engine.hasDisk, title: "\(engine.machine.shortName) disk",
                         detail: engine.diskName.map { "\($0)" }
                            ?? "Pick \(engine.machine == .macOS9 ? "MacOS9.qcow2" : "Leopard.qcow2") on the SSD (PPCStudio folder).",
                         action: ("Choose…", { pickingDisk = true }))
                    if let diskError {
                        Text(diskError).foregroundStyle(.red).font(.footnote).padding(.bottom, 10)
                    }
                    Divider()
                    SettingsRows(engine: engine)
                    }
                }
                .padding(.horizontal, 18)
                .background(.white.opacity(0.08), in: .rect(cornerRadius: 16))

                Button {
                    engine.start()
                } label: {
                    Label("Start \(engine.machine.shortName)", systemImage: "power").font(.title3.bold()).padding(.horizontal, 24).padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
                .disabled(!engine.canStart)

                Text(engine.machine == .mac128K
                     ? "The 128K has no Shut Down: when its floppy is quiet, Force Stop (two-finger tap) is its power switch. iPadOS pauses it while Boot Chime isn't on screen."
                     : "Shut \(engine.machine.shortName) down from \(engine.machine == .macOS9 ? "its Special menu" : "its Apple menu") before unplugging the SSD. iPadOS pauses it while Boot Chime isn't on screen.")
                    .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                Text("Build \(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?")")
                    .font(.caption2).foregroundStyle(.tertiary)
            }
            .frame(maxWidth: 560)
            .padding()
            .frame(maxWidth: .infinity)
        }
        .foregroundStyle(.white)
        .preferredColorScheme(.dark)
    }

    private func step(done: Bool, title: String, detail: String, action: (String, () -> Void)? = nil) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: done ? "checkmark.circle.fill" : "circle.dashed")
                .font(.title2)
                .foregroundStyle(done ? .green : .secondary)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.headline)
                Text(detail).font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer()
            if let action {
                Button(action.0, action: action.1).buttonStyle(.bordered)
            }
        }
        .padding(.vertical, 14)
    }
}

private struct SettingsRows: View {
    var engine: VMEngine
    @State private var memory = VMEngine.shared.memoryMB
    @State private var resolution = VMEngine.shared.resolution

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Memory").font(.headline)
                Spacer()
                Picker("Memory", selection: $memory) {
                    ForEach([1024, 1536, 2048], id: \.self) { Text("\($0 / 1024 == 2 ? "2 GB" : $0 == 1536 ? "1.5 GB" : "1 GB")").tag($0) }
                }
                .onChange(of: memory) { engine.memoryMB = memory }
            }
            .padding(.vertical, 10)
            Divider()
            HStack {
                Text("Screen size").font(.headline)
                Spacer()
                Picker("Screen size", selection: $resolution) {
                    ForEach(VMEngine.resolutions.indices, id: \.self) { i in
                        let size = VMEngine.resolutions[i]
                        Text(size.replacingOccurrences(of: "x", with: " × ") + (i == 0 ? " · best fit" : "")).tag(size)
                    }
                }
                .onChange(of: resolution) { engine.resolution = resolution }
            }
            .padding(.vertical, 10)
        }
    }
}

private struct StoppedView: View {
    var error: String?
    var name: String

    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: error == nil ? "checkmark.circle" : "exclamationmark.triangle")
                .font(.system(size: 56))
                .foregroundStyle(error == nil ? .green : .orange)
            Text(error == nil ? "\(name) has shut down" : "\(name) stopped").font(.title.bold())
            if let error {
                Text(error).font(.callout.monospaced()).foregroundStyle(.secondary)
                    .frame(maxWidth: 640, alignment: .leading)
                    .padding().background(.white.opacity(0.08), in: .rect(cornerRadius: 12))
            } else {
                Text("It's safe to unplug the SSD.").foregroundStyle(.secondary)
            }
            Text("QEMU can only run once per launch, so quit Boot Chime and open it again to start a Mac again.")
                .font(.footnote).foregroundStyle(.secondary)
            Button("Quit Boot Chime") { exit(0) }.buttonStyle(.borderedProminent)
        }
        .padding()
        .foregroundStyle(.white)
        .preferredColorScheme(.dark)
    }
}

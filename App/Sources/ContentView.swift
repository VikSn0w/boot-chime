import SwiftUI

struct ContentView: View {
    @State private var vm = VMController.shared
    @State private var confirmingReset = false
    @State private var busy = false

    var body: some View {
        ZStack {
            Color.black
            ScreenView(vm: vm)
                .opacity(vm.hasScreen ? 1 : 0)
            if !vm.hasScreen {
                placeholder
            }
        }
        .overlay(alignment: .top) {
            if vm.hasScreen && vm.machine == .macOS9 && !vm.pointerCaptured {
                Text("Click to use the mouse in Mac OS 9 · Control-Option gives it back")
                    .font(.callout)
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .background(.regularMaterial, in: .capsule)
                    .padding(.top, 8)
                    .allowsHitTesting(false)
            }
        }
        .ignoresSafeArea(edges: .bottom)
        .frame(minWidth: 640, minHeight: 400)
        .toolbar { toolbar }
        .windowToolbarFullScreenVisibility(.onHover)
        .navigationTitle(vm.isRunning ? "Boot Chime · \(vm.machine.shortName)" : "Boot Chime")
        .navigationSubtitle(subtitle)
        .confirmationDialog(
            "Reset Leopard to a clean install?",
            isPresented: $confirmingReset
        ) {
            Button("Reset", role: .destructive) { perform { await vm.reset() } }
        } message: {
            Text("Everything changed since Leopard and Xcode were installed is erased: files, settings, apps and any suspended session.")
        }
    }

    // MARK: - Toolbar

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            Circle()
                .fill(statusColor)
                .frame(width: 9, height: 9)
                .help(vm.state.label)
        }
        ToolbarItemGroup(placement: .primaryAction) {
            if vm.machine.hasSSH {
                Button {
                    vm.openSharedFolder()
                } label: {
                    Label("Shared Folder", systemImage: "folder")
                }
                .help("Open the folder synced with Shared on Leopard's desktop")

                Button {
                    vm.openTerminal()
                } label: {
                    Label("Terminal", systemImage: "terminal")
                }
                .help("Open a Terminal session inside Leopard")
                .disabled(vm.state != .running)
            }

            if vm.state == .stopped {
                Button {
                    vm.start()
                } label: {
                    Label(startTitle, systemImage: "play.fill")
                }
                .help(vm.hasSuspendedSession ? "Resume \(vm.machine.shortName) where you left off" : "Start \(vm.machine.shortName)")
            } else if vm.machine == .mac128K {
                Button {
                    perform { await vm.shutDown() }
                } label: {
                    Label("Switch Off", systemImage: "power")
                }
                .help("Switch the Macintosh 128K off, like its power switch; its disks are already saved")
            } else {
                Button {
                    perform { await vm.suspend() }
                } label: {
                    Label("Suspend", systemImage: "moon.zzz")
                }
                .help("Save \(vm.machine.shortName)'s session and stop; Resume continues where you left off")
                .disabled(busy || vm.state != .running)
            }

            Menu {
                if vm.machine.usesQEMU {
                    Button("Shut Down") { perform { await vm.shutDown() } }
                        .disabled(vm.state != .running && vm.state != .booting)
                    Button("Force Stop") { perform { await vm.forceStop() } }
                        .disabled(vm.state == .stopped)
                } else {
                    Button("Insert Disk…") { insert128KDisk() }
                        .disabled(vm.state != .running)
                    Button("Show the 128K's Files in Finder") {
                        try? FileManager.default.createDirectory(at: vm.mac128KFolder, withIntermediateDirectories: true)
                        NSWorkspace.shared.open(vm.mac128KFolder)
                    }
                }
                if vm.machine == .leopard {
                    Divider()
                    Button("Reset to Clean Install…") { confirmingReset = true }
                        .disabled(vm.state != .stopped)
                }
            } label: {
                Label("More", systemImage: "ellipsis.circle")
            }
            .help("More actions")
        }
    }

    private var subtitle: String {
        switch vm.state {
        case .running:
            if let seconds = vm.bootSeconds {
                return "Running · \(vm.resuming ? "resumed" : "ready") in \(seconds)s"
            }
            return "Running"
        case .booting:
            return vm.resuming ? "Resuming…" : vm.state.label
        case .stopped:
            return vm.hasSuspendedSession ? "Suspended" : "Stopped"
        default:
            return vm.state.label
        }
    }

    private var startTitle: String { vm.hasSuspendedSession ? "Resume" : "Start" }

    private var statusColor: Color {
        switch vm.state {
        case .stopped: .gray
        case .booting, .shuttingDown, .suspending: .orange
        case .running: .green
        }
    }

    // MARK: - Placeholder

    /// Shown while there's no guest screen: stopped, or before QEMU's first frame.
    private var placeholder: some View {
        VStack(spacing: 22) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 112, height: 112)
            VStack(spacing: 6) {
                Text(vm.machine.name)
                    .font(.title.weight(.semibold))
                Text(vm.machine.details)
                    .foregroundStyle(.secondary)
            }
            if vm.state == .stopped {
                Picker("Machine", selection: $vm.machine) {
                    ForEach(Machine.allCases) { Text($0.shortName).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 260)
            }
            switch vm.state {
            case .stopped:
                Button {
                    vm.start()
                } label: {
                    Label(startTitle, systemImage: "play.fill")
                        .padding(.horizontal, 10)
                }
                .controlSize(.large)
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            case .booting, .shuttingDown, .suspending:
                ProgressView().controlSize(.small)
            case .running:
                Text("Running in a separate QEMU window")
                    .foregroundStyle(.secondary)
            }
            if let error = vm.errorMessage {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red)
                    .font(.callout)
                    .textSelection(.enabled)
                    .frame(maxWidth: 460)
            }
        }
        .foregroundStyle(.white)
        .padding(32)
        .environment(\.colorScheme, .dark)
    }

    /// Puts another floppy (e.g. one with programs) into the 128K's free
    /// drive. Eject it from the 128K's Finder (File › Eject).
    private func insert128KDisk() {
        let panel = NSOpenPanel()
        panel.message = "Choose a 400K floppy image (.dsk or .image) to insert into the Macintosh 128K"
        panel.directoryURL = vm.mac128KFolder
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            Mac128K.shared.insertDisk(url)
        }
    }

    private func perform(_ action: @escaping @MainActor () async -> Void) {
        busy = true
        Task {
            await action()
            busy = false
        }
    }
}

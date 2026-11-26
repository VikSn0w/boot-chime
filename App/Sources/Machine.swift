import Foundation

/// The emulated Macs Boot Chime can run. Leopard and Mac OS 9 are QEMU
/// Power Mac G4s, differing in disk, QEMU build and how the app talks to the
/// guest; the Macintosh 128K is Mini vMac (Mac128K.swift).
enum Machine: String, CaseIterable, Identifiable {
    case leopard
    case macOS9 = "os9"
    case mac128K = "mac128k"

    var id: String { rawValue }

    var name: String {
        switch self {
        case .leopard: "Leopard Build Mac"
        case .macOS9: "Mac OS 9"
        case .mac128K: "Macintosh 128K"
        }
    }

    var shortName: String {
        switch self {
        case .leopard: "Leopard"
        case .macOS9: "Mac OS 9"
        case .mac128K: "Mac 128K"
        }
    }

    var details: String {
        switch self {
        case .leopard: "Mac OS X 10.5 · Xcode 3.1.2 · Power Mac G4 · 2 GB"
        case .macOS9: "Mac OS 9.2.2 · Power Mac G4 · 1 GB · sound"
        case .mac128K: "1984 · 68000 at 8 MHz · 128 KB · 512 × 342 · sound"
        }
    }

    /// Leopard runs an SSH server the app uses for readiness, shutdown, the
    /// pointer helper, the shared folder and Terminal. Mac OS 9 has none:
    /// the app relies on QEMU alone, and the pointer is captured.
    var hasSSH: Bool { self == .leopard }

    /// Runs in QEMU (a Power Mac G4); the 128K runs in Mini vMac.
    var usesQEMU: Bool { self != .mac128K }

    /// The suspend marker run-vm.sh checks (see run-vm.sh).
    var suspendedMarkerName: String {
        switch self {
        case .leopard: "suspended"
        case .macOS9, .mac128K: "suspended-\(rawValue)"
        }
    }

    static var saved: Machine {
        get { UserDefaults.standard.string(forKey: "machine").flatMap(Machine.init) ?? .leopard }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "machine") }
    }
}

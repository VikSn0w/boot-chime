import Foundation

/// Small C helpers in guest/ that run inside Leopard. Their source is piped
/// over SSH and compiled there with the guest's own gcc.
enum GuestTools {
    /// A shell command that reads the tool's source from stdin and recompiles
    /// ~/bin/<name> only when the source changed or the binary is missing.
    static func installCommand(_ name: String) -> String {
        let bin = "~/bin/\(name)"
        return "mkdir -p ~/bin && cat > \(bin).c.new && "
            + "if cmp -s \(bin).c.new \(bin).c && test -x \(bin); then rm \(bin).c.new; "
            + "else mv \(bin).c.new \(bin).c && "
            + "gcc -arch ppc -o \(bin) \(bin).c -framework ApplicationServices; fi"
    }

    static func source(_ name: String, root: URL) -> String {
        (try? String(contentsOf: root.appending(path: "guest/\(name).c"), encoding: .utf8)) ?? ""
    }
}

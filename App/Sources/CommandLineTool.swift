import AppKit

/// Puts `ppcbuild` on the PATH as a symlink in /usr/local/bin, asking for an
/// administrator password through the standard macOS prompt when that folder
/// isn't writable.
@MainActor
enum CommandLineTool {
    static let linkPath = "/usr/local/bin/ppcbuild"

    static func install() {
        let target = VMController.shared.root.appending(path: "scripts/ppcbuild").path
        let alert = NSAlert()
        do {
            try link(target)
            alert.messageText = "ppcbuild is installed"
            alert.informativeText = """
                Build a project for PowerPC from any Terminal window:

                    ppcbuild path/to/project

                Products are copied to build-ppc/ inside the project. \
                Run ppcbuild --help for options.
                """
        } catch {
            alert.alertStyle = .warning
            alert.messageText = "Couldn't install ppcbuild"
            alert.informativeText = error.localizedDescription
        }
        alert.runModal()
    }

    private static func link(_ target: String) throws {
        let fm = FileManager.default
        if let existing = try? fm.destinationOfSymbolicLink(atPath: linkPath), existing == target { return }
        if fm.fileExists(atPath: linkPath),
           (try? fm.attributesOfItem(atPath: linkPath)[.type] as? FileAttributeType) != .typeSymbolicLink {
            throw error("\(linkPath) already exists and isn't a link; remove it first.")
        }

        let dir = (linkPath as NSString).deletingLastPathComponent
        if fm.isWritableFile(atPath: dir) {
            try? fm.removeItem(atPath: linkPath)
            try fm.createSymbolicLink(atPath: linkPath, withDestinationPath: target)
            return
        }
        // /usr/local/bin is root-owned on a fresh Mac: let macOS ask for the password.
        let command = "mkdir -p \(quoted(dir)) && ln -sf \(quoted(target)) \(quoted(linkPath))"
        let script = "do shell script \"\(command.replacingOccurrences(of: "\"", with: "\\\""))\" "
            + "with administrator privileges"
        var errorInfo: NSDictionary?
        NSAppleScript(source: script)?.executeAndReturnError(&errorInfo)
        if let errorInfo {
            throw error(errorInfo[NSAppleScript.errorMessage] as? String ?? "The installation was cancelled.")
        }
    }

    private static func quoted(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }

    private static func error(_ message: String) -> NSError {
        NSError(domain: "PPCStudio", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
    }
}

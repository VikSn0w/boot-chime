import Foundation

/// Two-way sync between <project>/shared on the Mac and ~/Desktop/Shared in
/// Leopard. Newest modification time wins; a file deleted on one side since
/// the last sync is deleted on the other. Files travel as tar over SSH because
/// Leopard's rsync is too old for macOS's openrsync.
@MainActor
final class SharedFolderSync {
    struct Entry: Codable, Equatable {
        var mtime: Int
        var size: Int

        func matches(_ other: Entry) -> Bool { abs(mtime - other.mtime) <= 1 && size == other.size }
    }

    static let guestDir = "Desktop/Shared"
    let hostDir: URL
    private let sshConfig: String
    private let stateFile: URL
    /// Each side's files as of the last completed sync, by relative path.
    private var base: [String: Entry]
    private var task: Task<Void, Never>?

    init(root: URL, sshConfig: String) {
        hostDir = root.appending(path: "shared")
        self.sshConfig = sshConfig
        stateFile = root.appending(path: "vm/shared-sync.json")
        base = (try? JSONDecoder().decode([String: Entry].self, from: Data(contentsOf: stateFile))) ?? [:]
    }

    func start(interval: Duration = .seconds(4)) {
        stop()
        try? FileManager.default.createDirectory(at: hostDir, withIntermediateDirectories: true)
        task = Task {
            while !Task.isCancelled {
                await syncOnce()
                try? await Task.sleep(for: interval)
            }
        }
    }

    func stop() {
        task?.cancel()
        task = nil
    }

    func syncOnce() async {
        guard let guest = await guestListing() else { return }
        let host = hostListing()
        var push: [String] = [], pull: [String] = [], deleteHost: [String] = [], deleteGuest: [String] = []
        var next: [String: Entry] = [:]

        for path in Set(host.keys).union(guest.keys).union(base.keys) {
            let h = host[path], g = guest[path], b = base[path]
            switch (h, g) {
            case let (h?, g?):
                if h.matches(g) {
                    next[path] = h
                } else if h.mtime > g.mtime {
                    push.append(path); next[path] = h
                } else {
                    pull.append(path); next[path] = g
                }
            case let (h?, nil):
                if let b, h.matches(b) { deleteHost.append(path) } else { push.append(path); next[path] = h }
            case let (nil, g?):
                if let b, g.matches(b) { deleteGuest.append(path) } else { pull.append(path); next[path] = g }
            case (nil, nil):
                break
            }
        }
        guard !(push.isEmpty && pull.isEmpty && deleteHost.isEmpty && deleteGuest.isEmpty) else {
            if next != base { save(next) }
            return
        }

        let ssh = "ssh -F \(quote(sshConfig)) -o BatchMode=yes ppc-vm"
        let hostPath = quote(hostDir.path)
        var ok = true
        if !push.isEmpty {
            ok = await Shell.run("/bin/zsh", ["-c",
                "cd \(hostPath) && COPYFILE_DISABLE=1 tar --format ustar --no-mac-metadata --no-xattrs -cf - -T - "
                + "| \(ssh) 'mkdir -p \(Self.guestDir) && tar -C \(Self.guestDir) -xf -'"],
                input: lines(push)).ok && ok
        }
        if !pull.isEmpty {
            ok = await Shell.run("/bin/zsh", ["-c",
                "\(ssh) 'cd \(Self.guestDir) && tar -cf - -T -' | tar -C \(hostPath) -xf -"],
                input: lines(pull)).ok && ok
        }
        if !deleteGuest.isEmpty {
            ok = await Shell.run("/bin/zsh", ["-c",
                "\(ssh) 'cd \(Self.guestDir) && while read -r f; do rm -f \"$f\"; done'"],
                input: lines(deleteGuest)).ok && ok
        }
        for path in deleteHost {
            try? FileManager.default.removeItem(at: hostDir.appending(path: path))
        }
        // On failure keep the old base so the next pass retries instead of
        // mistaking a missed copy for a deletion.
        if ok { save(next) }
    }

    // MARK: - Listings

    private func hostListing() -> [String: Entry] {
        var result: [String: Entry] = [:]
        let keys: [URLResourceKey] = [.isRegularFileKey, .contentModificationDateKey, .fileSizeKey]
        guard let walker = FileManager.default.enumerator(at: hostDir, includingPropertiesForKeys: keys) else {
            return result
        }
        let prefix = hostDir.standardizedFileURL.path + "/"
        for case let url as URL in walker {
            guard url.lastPathComponent != ".DS_Store",
                  let values = try? url.resourceValues(forKeys: Set(keys)), values.isRegularFile == true,
                  let date = values.contentModificationDate else { continue }
            let path = String(url.standardizedFileURL.path.dropFirst(prefix.count))
            result[path] = Entry(mtime: Int(date.timeIntervalSince1970), size: values.fileSize ?? 0)
        }
        return result
    }

    /// nil when the guest can't be listed (not reachable), so nothing is
    /// mistaken for a deletion.
    private func guestListing() async -> [String: Entry]? {
        let result = await Shell.run("/usr/bin/ssh", [
            "-F", sshConfig, "-o", "BatchMode=yes", "-o", "ConnectTimeout=5", "ppc-vm",
            "mkdir -p \(Self.guestDir) && cd \(Self.guestDir) && find . -type f ! -name .DS_Store -print0 "
                + "| xargs -0 stat -f '%m %z %N' 2>/dev/null; echo END",
        ])
        guard result.ok, result.output.contains("END") else { return nil }
        var entries: [String: Entry] = [:]
        for line in result.output.split(separator: "\n") {
            let parts = line.split(separator: " ", maxSplits: 2)
            guard parts.count == 3, let mtime = Int(parts[0]), let size = Int(parts[1]) else { continue }
            var path = String(parts[2])
            if path.hasPrefix("./") { path.removeFirst(2) }
            entries[path] = Entry(mtime: mtime, size: size)
        }
        return entries
    }

    // MARK: - Helpers

    private func save(_ state: [String: Entry]) {
        base = state
        if let data = try? JSONEncoder().encode(state) { try? data.write(to: stateFile) }
    }

    private func lines(_ paths: [String]) -> String { paths.joined(separator: "\n") + "\n" }

    private func quote(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }
}

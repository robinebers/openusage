import Foundation

extension AntigravityCLI {
    func home(_ profile: UUID) -> URL {
        root.appending(path: profile.uuidString, directoryHint: .isDirectory)
    }

    func checkRoot(create: Bool = false) throws {
        let fm = FileManager.default
        for directory in [root.deletingLastPathComponent(), root] {
            if create {
                try fm.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            }
            let attributes = try fm.attributesOfItem(atPath: directory.path)
            guard attributes[.type] as? FileAttributeType == .typeDirectory,
                  attributes[.ownerAccountID] as? UInt32 == getuid(),
                  let mode = attributes[.posixPermissions] as? Int, mode & 0o022 == 0 else {
                throw ProviderError.signInExpired(.antigravity)
            }
        }
    }

    func checkHome(_ directory: URL) throws {
        try checkRoot()
        let fm = FileManager.default
        let attributes = try fm.attributesOfItem(atPath: directory.path)
        guard attributes[.type] as? FileAttributeType == .typeDirectory,
              attributes[.posixPermissions] as? Int == 0o700,
              attributes[.ownerAccountID] as? UInt32 == getuid() else {
            throw ProviderError.signInExpired(.antigravity)
        }
        var pendingLog: String?
        var directories = [(directory, "")]
        while let (parent, prefix) = directories.popLast() {
            for entry in try fm.contentsOfDirectory(at: parent, includingPropertiesForKeys: nil) {
                let path = prefix + entry.lastPathComponent
                let info = try fm.attributesOfItem(atPath: entry.path)
                switch info[.type] as? FileAttributeType {
                case .typeDirectory: directories.append((entry, path + "/"))
                case .typeRegular where info[.referenceCount] as? Int == 1:
                    if path == pendingLog { pendingLog = nil }
                case .typeSymbolicLink where path == ".gemini/antigravity-cli/cli.log":
                    // agy links cli.log to its current log. Verify the file on descent without following the link.
                    let target = try fm.destinationOfSymbolicLink(atPath: entry.path)
                    guard target.wholeMatch(of: #/log/cli-[0-9]{8}_[0-9]{6}\.log/#) != nil else {
                        throw ProviderError.signInExpired(.antigravity)
                    }
                    pendingLog = prefix + target
                default: throw ProviderError.signInExpired(.antigravity)
                }
            }
        }
        guard pendingLog == nil else { throw ProviderError.signInExpired(.antigravity) }
    }

    /// agy starts a new log on every run and never deletes old ones, so keep only the one `cli.log`
    /// points to. Call after `checkHome`, which rules out links and shared files in the folder.
    func pruneLogs(_ directory: URL) {
        let fm = FileManager.default
        let folder = directory.appending(path: ".gemini/antigravity-cli", directoryHint: .isDirectory)
        let current = try? fm.destinationOfSymbolicLink(atPath: folder.appending(path: "cli.log").path)
        guard let names = try? fm.contentsOfDirectory(atPath: folder.appending(path: "log").path) else { return }
        for name in names where "log/" + name != current && name.wholeMatch(of: #/cli-[0-9]{8}_[0-9]{6}\.log/#) != nil {
            do { try fm.removeItem(at: folder.appending(path: "log/" + name)) } catch {
                AppLog.error(LogTag.auth("antigravity"), "could not remove an old CLI log")
            }
        }
    }

    private func pending(_ id: UUID) -> URL {
        home(id).appending(path: ".openusage-pending")
    }

    func markPending(_ id: UUID) throws {
        try checkHome(home(id))
        try Data().write(to: pending(id), options: .withoutOverwriting)
    }

    func accept(_ id: UUID) throws {
        try checkHome(home(id))
        try FileManager.default.removeItem(at: pending(id))
    }

    @MainActor
    func recoverInterruptedSignIns(defaults: UserDefaults) {
        let fm = FileManager.default
        do {
            try checkRoot()
            let stored = defaults.object(forKey: AccountStore.storageKey) ?? Data("[]".utf8)
            guard let data = stored as? Data, let entries = try JSONSerialization.jsonObject(with: data) as? [Any] else {
                throw ProviderError.invalidResponse
            }
            let ids = Set(entries.compactMap { entry -> UUID? in
                let profile = (entry as? [String: Any])?["antigravityProfile"] as? [String: Any]
                return (profile?["id"] as? String).flatMap(UUID.init)
            })
            for name in try fm.contentsOfDirectory(atPath: root.path) {
                guard let id = UUID(uuidString: name), name == id.uuidString,
                      (try? fm.attributesOfItem(atPath: home(id).path)[.type] as? FileAttributeType) == .typeDirectory,
                      (try? fm.attributesOfItem(atPath: pending(id).path)[.type] as? FileAttributeType) == .typeRegular else { continue }
                do {
                    if ids.contains(id) { try accept(id) } else { try remove(profile: id) }
                } catch {
                    AppLog.error(LogTag.auth("antigravity"), "could not recover an interrupted sign-in")
                }
            }
        } catch CocoaError.fileReadNoSuchFile {
            return
        } catch {
            AppLog.error(LogTag.auth("antigravity"), "could not recover interrupted sign-ins")
        }
    }
}

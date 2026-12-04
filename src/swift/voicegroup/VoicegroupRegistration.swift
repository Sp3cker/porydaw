import Foundation

struct VoicegroupRegistration {
    enum BankSyntax {
        case matchSiblings
        case legacyLabel(crlf: Bool)
    }

    struct Plan {
        let edit: Edit
        let syntax: BankSyntax
    }

    private static let hubPaths = ["sound/voice_groups.inc", "sound/voicegroups.inc"]
    private static let parentPath = "data/sound_data.s"
    private static let setupIncludes: Set<String> = [
        "asm/macros.inc", "asm/macros/m4a.inc", "asm/macros/music_voice.inc",
    ]

    struct Assembly {
        let path: String
        let bytes: Data
        let includes: [Int: String]

        init(path: String, bytes: [UInt8]) {
            self.path = path
            self.bytes = Data(bytes)
            var includes: [Int: String] = [:]
            for (index, line) in bytes.split(separator: 10, omittingEmptySubsequences: false).enumerated() {
                if let include = VoicegroupLocator.includePath(in: line) { includes[index] = include }
            }
            self.includes = includes
        }

        func edit(inserting relative: String, before index: Int?) -> Edit {
            let split = ProjectFileStore.splitLines(bytes)
            var lines = split.lines
            let anchorIndex = index ?? lines.indices.last
            let anchor = anchorIndex.map { lines[$0] }
            let crlf =
                anchor?.last == 13
                || (split.crlf && anchorIndex == lines.indices.last && !split.endsWithNewline)
            var line = anchor.map(leadingWhitespace) ?? Data()
            line.append(contentsOf: ".include \"\(relative)\"".utf8)
            if index == nil && crlf && !split.endsWithNewline, let last = lines.indices.last {
                if lines[last].last != 13 { lines[last].append(13) }
            } else if crlf {
                line.append(13)
            }
            lines.insert(line, at: index ?? lines.count)
            return edit(with: lines, endsWithNewline: split.endsWithNewline)
        }

        func edit(removing indices: Set<Int>) -> Edit {
            let split = ProjectFileStore.splitLines(bytes)
            let lines = split.lines.enumerated().compactMap { indices.contains($0.offset) ? nil : $0.element }
            return edit(with: lines, endsWithNewline: split.endsWithNewline)
        }

        private func edit(with lines: [Data], endsWithNewline: Bool) -> Edit {
            Edit(
                path: path, original: bytes,
                replacement: ProjectFileStore.joinLines(lines, endsWithNewline: endsWithNewline))
        }

        var hasBankDeclarations: Bool {
            VoicegroupSource.declarations(in: [UInt8](bytes)).contains { $0.symbol.hasPrefix("voicegroup") }
        }

        func hasUnambiguousAnchor(_ index: Int) -> Bool {
            // A conditional or macro before the anchor requires build context the importer does not have.
            ![UInt8](bytes).split(separator: 10, omittingEmptySubsequences: false).prefix(index).contains { raw in
                let word = AsmLine.content(raw).prefix { !AsmLine.isSpace($0) }
                return word.starts(with: ".if".utf8)
                    || [".macro", ".rept", ".irp", ".irpc"].contains(AsmLine.text(word))
            }
        }
    }

    struct Edit {
        let path: String
        let original: Data
        let replacement: Data

        func publish() throws {
            guard try ProjectFileStore.read(path) == original else {
                throw VoicegroupCreateError(message: "\(path) changed while preparing voicegroup registration.")
            }
            try ProjectFileStore.writeAtomic(path, data: replacement)
        }
    }

    private let root: URL
    private let caseSensitivePaths: Bool

    init(projectRoot: String) {
        let root = URL(filePath: projectRoot).resolvingSymlinksInPath()
        self.root = root
        caseSensitivePaths =
            (try? root.resourceValues(forKeys: [.volumeSupportsCaseSensitiveNamesKey]).volumeSupportsCaseSensitiveNames)
            ?? true
    }

    private func url(_ path: String) -> URL {
        let clean = ProjectFileStore.cleanPath(path)
        return ProjectFileStore.isAbsolutePath(clean) ? URL(filePath: clean) : root.appendingPathComponent(clean)
    }

    private func key(_ path: String) -> String { caseSensitivePaths ? path : path.lowercased() }

    private func includeKey(_ path: String) -> String {
        let url = url(path)
        if let link = try? FileManager.default.destinationOfSymbolicLink(atPath: url.path) {
            let target = URL(filePath: link, relativeTo: url.deletingLastPathComponent())
            return key(target.standardizedFileURL.resolvingSymlinksInPath().path)
        }
        return key(url.resolvingSymlinksInPath().path)
    }

    private func isPresent(_ path: String) -> Bool {
        NativeFileSystem.kind(path) != nil || (try? FileManager.default.destinationOfSymbolicLink(atPath: path)) != nil
    }

    private func projectWritePath(_ url: URL) throws -> String {
        let resolved = url.resolvingSymlinksInPath().path
        let rootPath = root.path
        guard key(resolved).hasPrefix(key(rootPath.hasSuffix("/") ? rootPath : rootPath + "/")) else {
            throw VoicegroupCreateError(message: "\(url.path) resolves outside the project.")
        }
        return resolved
    }

    private func readAssembly(_ relative: String) throws -> Assembly? {
        let requested = url(relative)
        guard isPresent(requested.path) else { return nil }
        guard NativeFileSystem.kind(requested.path) == .regular else {
            throw ProjectFileStoreError.cannotRead(path: requested.path)
        }
        let path = try projectWritePath(requested)
        return Assembly(path: path, bytes: try VoicegroupText.read(path))
    }

    func checkDependencies(_ source: Assembly) throws {
        for include in source.includes.values.sorted() {
            guard NativeFileSystem.kind(url(include).path) == .regular else {
                throw VoicegroupCreateError(
                    message: "Required voicegroup include \(include) is missing from the target project.")
            }
        }
    }

    private func isBankInclude(_ include: String) -> Bool {
        if ProjectFileStore.cleanPath(include).hasPrefix("sound/voicegroups/") { return true }
        let path = url(include).path
        guard NativeFileSystem.kind(path) == .regular, let bytes = try? VoicegroupText.read(path) else {
            return false
        }
        if VoicegroupSource.declarations(in: bytes).contains(where: { $0.symbol.hasPrefix("voicegroup") }) {
            return true
        }
        return ((try? VoicegroupText.parse(bytes: bytes).endIndex) ?? 0) > 0
    }

    func prepare(
        _ relative: String, checking symbols: Set<String> = [], includes: [String] = []
    ) throws -> Plan {
        let hubs = try Self.hubPaths.compactMap(readAssembly)
        guard let first = hubs.first else {
            throw VoicegroupCreateError(
                message: "No voicegroup include index exists in this project's sound directory.")
        }
        let parent = try readAssembly(Self.parentPath)
        let sources = hubs + (parent.map { [$0] } ?? [])
        let targetKey = includeKey(relative)
        if sources.contains(where: { $0.includes.values.contains { includeKey($0) == targetKey } }) {
            throw VoicegroupCreateError(message: "\(relative) is already referenced by an assembly include.")
        }
        if !includes.isEmpty {
            let registered = Set(sources.flatMap { $0.includes.values.map(includeKey) })
            if let duplicate = includes.first(where: { registered.contains(includeKey($0)) }) {
                throw VoicegroupCreateError(
                    message: "Voicegroup include \(duplicate) is already included by the project.")
            }
        }
        // A project can include a bank outside the directories the catalog scans.
        if !symbols.isEmpty {
            let paths = Set(hubs.flatMap { $0.includes.values })
            for include in paths where !Self.setupIncludes.contains(ProjectFileStore.cleanPath(include)) {
                guard let bytes = try? VoicegroupText.read(url(include).path) else { continue }
                for declaration in VoicegroupSource.declarations(in: bytes)
                where declaration.symbol.hasPrefix("voicegroup") {
                    if symbols.contains(declaration.symbol) {
                        throw VoicegroupCreateError(message: "\(declaration.symbol) already exists.")
                    }
                }
            }
        }
        let anchors =
            parent.map { source in
                source.includes.compactMap { index, include -> (Assembly, Int)? in
                    hubs.first { key($0.path) == includeKey(include) }.map { ($0, index) }
                }
            } ?? []
        guard anchors.count <= 1, !anchors.isEmpty || Set(hubs.map(\.path)).count == 1 else {
            throw VoicegroupCreateError(message: "Cannot choose one active voicegroup index.")
        }
        let hub = anchors.first?.0 ?? first
        let monolithic = hub.hasBankDeclarations
        if !monolithic {
            let bank = hub.includes.lazy.filter { !Self.setupIncludes.contains(ProjectFileStore.cleanPath($0.value)) }
                .min { $0.key < $1.key }
            if let bank, !isBankInclude(bank.value) {
                throw VoicegroupCreateError(
                    message: "Cannot identify the first bank include \(bank.value) in \(hub.path).")
            }
            let index = bank?.key
            let anchor = index ?? ProjectFileStore.splitLines(hub.bytes).lines.count
            if hub.hasUnambiguousAnchor(anchor) {
                // All existing bank includes retain their original successor, including short fragments.
                return Plan(edit: hub.edit(inserting: relative, before: index), syntax: .matchSiblings)
            }
        }
        guard let parent, let (_, hubAnchor) = anchors.first, parent.hasUnambiguousAnchor(hubAnchor) else {
            throw VoicegroupCreateError(
                message: "Cannot find a safe voicegroup include before the existing banks in \(hub.path).")
        }
        let insertion =
            parent.includes.compactMap { index, include in
                index < hubAnchor && isBankInclude(include) ? index : nil
            }.min() ?? hubAnchor
        let syntax: BankSyntax =
            monolithic
            ? .legacyLabel(crlf: ProjectFileStore.splitLines(hub.bytes).crlf) : .matchSiblings
        return Plan(edit: parent.edit(inserting: relative, before: insertion), syntax: syntax)
    }

    func targetPath(_ relative: String, creating: Bool) throws -> String {
        let requested = url(relative)
        if creating, isPresent(requested.path) {
            throw VoicegroupCreateError(message: "\(requested.path) already exists.")
        }
        let directory = try projectWritePath(requested.deletingLastPathComponent())
        return directory + "/" + requested.lastPathComponent
    }

    func publishBank(_ bytes: Data, to target: String, registration: Edit) throws {
        let directory = URL(filePath: target).deletingLastPathComponent().path
        try ProjectFileStore.mkpath(directory)
        let staged = directory + "/." + UUID().uuidString + ".tmp"
        defer { try? ProjectFileStore.remove(staged) }
        try ProjectFileStore.writeAtomic(staged, data: bytes)
        guard !isPresent(target) else { throw VoicegroupCreateError(message: "\(target) already exists.") }
        try ProjectFileStore.move(from: staged, to: target)
        do {
            try registration.publish()
        } catch let failure {
            do { try ProjectFileStore.remove(target) } catch {
                throw VoicegroupCreateError(
                    message: "\(failure.localizedDescription) Rollback failed: \(error.localizedDescription)")
            }
            throw failure
        }
    }

    func remove(_ relative: String) throws {
        let target = try targetPath(relative, creating: false)
        let targetKey = includeKey(relative)
        var seen: Set<String> = []
        var edits: [Edit] = []
        for relative in Self.hubPaths + [Self.parentPath] {
            guard let source = try readAssembly(relative), seen.insert(key(source.path)).inserted else { continue }
            let indices = Set(source.includes.compactMap { includeKey($0.value) == targetKey ? $0.key : nil })
            if !indices.isEmpty { edits.append(source.edit(removing: indices)) }
        }
        for edit in edits { try edit.publish() }
        try ProjectFileStore.remove(target)
    }
}

/// Leading spaces and tabs of a raw line, mirroring the fork's leadingWs.
private func leadingWhitespace(_ raw: Data) -> Data {
    var end = raw.startIndex
    while end < raw.endIndex, raw[end] == 32 || raw[end] == 9 {
        end = raw.index(after: end)
    }
    return Data(raw[..<end])
}

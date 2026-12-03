import Foundation

/// Refusal from the per-file voicegroup writer. Refusal paths write nothing.
public struct VoicegroupCreateError: Error, LocalizedError {
    let message: String

    public var errorDescription: String? { message }
}

extension VoicegroupSource {
    /// Writes `sound/voicegroups/<name>.inc`, copying the source file's voice
    /// lines or the 128-line dummy template, in the siblings' header style.
    public static func createVoicegroup(
        projectRoot: String, name: String,
        copyFromFile: String, copySectionLabel: String
    ) throws {
        let dir = projectRoot + "/sound/voicegroups"
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: dir, isDirectory: &isDir),
            isDir.boolValue
        else {
            throw VoicegroupCreateError(message: "sound/voicegroups/ does not exist in this project.")
        }
        let target = dir + "/" + name + ".inc"
        guard !ProjectFileStore.exists(target) else {
            throw VoicegroupCreateError(message: "\(target) already exists.")
        }
        let style = siblingHeaderStyle(dir: dir)
        let body: [Data]
        if copyFromFile.isEmpty {
            body = [Data](repeating: Data(kitBlankChildLine.utf8), count: 128)
        } else {
            let bytes: Data
            do {
                bytes = try ProjectFileStore.read(copyFromFile)
            } catch {
                throw VoicegroupCreateError(message: "Cannot read \(copyFromFile)")
            }
            body = copiedVoicegroupLines(bytes, copySectionLabel: copySectionLabel)
            guard !body.isEmpty else {
                throw VoicegroupCreateError(message: "No voice lines found to copy in \(copyFromFile)")
            }
        }
        var lines: [Data] = []
        if style.labelStyle {
            if style.alignBeforeLabel { lines.append(Data("\t.align 2".utf8)) }
            lines.append(Data("voicegroup_\(name)::".utf8))
        } else {
            lines.append(Data("voice_group \(name)".utf8))
        }
        lines += body
        let eol: Data = style.crlf ? Data([13, 10]) : Data([10])
        var out = Data()
        for line in lines {
            out += line
            out += eol
        }
        do {
            try ProjectFileStore.write(target, data: out)
        } catch {
            throw VoicegroupCreateError(message: "Cannot write \(target)")
        }
    }

    /// Inserts a created voicegroup after the last include. A missing hub is a success no-op.
    public static func appendIncludeLine(projectRoot: String, name: String) throws {
        let hub = projectRoot + "/sound/voice_groups.inc"
        guard ProjectFileStore.exists(hub) else { return }
        try registerVoicegroup(name: name, in: hub, beforeVoicegroups: false)
    }

    /// Copies one standalone assembly voicegroup and registers it without rewriting its bytes.
    /// - Returns: The new project-relative include path.
    public static func importVoicegroup(projectRoot: String, source: URL) throws -> String {
        guard source.isFileURL, ["inc", "s"].contains(source.pathExtension.lowercased()) else {
            throw VoicegroupCreateError(message: "Choose a voicegroup .inc or .s file.")
        }
        let bytes: [UInt8]
        do {
            bytes = try VoicegroupText.read(source.path)
        } catch {
            throw VoicegroupCreateError(message: "Cannot read \(source.path).")
        }
        let groups = declarations(in: bytes).filter { $0.symbol.hasPrefix("voicegroup") }
        guard groups.count == 1, let symbol = groups.first?.symbol,
            symbol.utf8.allSatisfy(AsmLine.isWord),
            symbol.utf8.count < 256
        else {
            throw VoicegroupCreateError(message: "The file must declare one standalone voicegroup.")
        }
        let arg = String(symbol.dropFirst("voicegroup".count))
        let name = String(arg.drop(while: { $0 == "_" }))
        guard !name.isEmpty else {
            throw VoicegroupCreateError(message: "The voicegroup declaration has no name.")
        }
        let dir = projectRoot + "/sound/voicegroups"
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: dir, isDirectory: &isDirectory), isDirectory.boolValue else {
            throw VoicegroupCreateError(message: "sound/voicegroups/ does not exist in this project.")
        }
        let target = dir + "/" + name + ".inc"
        let locator = VoicegroupLocator(layout: ProjectLayout(projectRoot: projectRoot))
        guard !ProjectFileStore.exists(target), !catalogScan(projectRoot).groupArgs.contains(arg),
            locator.locate(voicegroupArg: arg) == nil
        else {
            throw VoicegroupCreateError(message: "A voicegroup named \(name) already exists.")
        }
        let hubs = [projectRoot + "/sound/voice_groups.inc", projectRoot + "/sound/voicegroups.inc"]
        guard let hub = hubs.first(where: ProjectFileStore.exists) else {
            throw VoicegroupCreateError(
                message: "No voicegroup include index exists in this project's sound directory.")
        }
        let temporary = dir + "/." + UUID().uuidString + ".tmp"
        defer { try? ProjectFileStore.remove(temporary) }
        try ProjectFileStore.writeAtomic(temporary, data: Data(bytes))
        try ProjectFileStore.move(from: temporary, to: target)
        do {
            try registerVoicegroup(name: name, in: hub, beforeVoicegroups: true)
        } catch {
            try ProjectFileStore.remove(target)
            throw error
        }
        return "sound/voicegroups/\(name).inc"
    }

    private static func registerVoicegroup(name: String, in hub: String, beforeVoicegroups: Bool) throws {
        let path = URL(filePath: hub).resolvingSymlinksInPath().path
        let content = try ProjectFileStore.read(path)
        let split = ProjectFileStore.splitLines(content)
        var lines = split.lines
        let include = "\"sound/voicegroups/\(name).inc\""
        var firstVoicegroup: Int?
        var lastInclude: Int?
        for (index, raw) in lines.enumerated() {
            let text = String(decoding: raw.last == 13 ? raw.dropLast() : raw[...], as: UTF8.self)
                .trimmingCharacters(in: .whitespaces)
            guard text.hasPrefix(".include") else { continue }
            let arguments = text.dropFirst(".include".count)
            guard arguments.first?.isWhitespace == true else { continue }
            let included = arguments.drop(while: \.isWhitespace)
            if included.hasPrefix(include) { return }
            if firstVoicegroup == nil, included.hasPrefix("\"sound/voicegroups/") {
                firstVoicegroup = index
            }
            lastInclude = index
        }
        // Inserting before existing banks preserves their include-to-include continuation.
        let before = beforeVoicegroups ? firstVoicegroup : nil
        let indent = (before ?? lastInclude).map { leadingWhitespace(lines[$0]) } ?? Data()
        var newLine = indent + Data(".include \(include)".utf8)
        if split.crlf { newLine.append(13) }
        lines.insert(newLine, at: before ?? lastInclude.map { $0 + 1 } ?? lines.count)
        try ProjectFileStore.writeAtomic(
            path, data: ProjectFileStore.joinLines(lines, endsWithNewline: split.endsWithNewline))
    }
}

/// Detects the sibling header style from the first `*.inc` by name.
fileprivate func siblingHeaderStyle(dir: String) -> (labelStyle: Bool, alignBeforeLabel: Bool, crlf: Bool) {
    guard let entries = try? FileManager.default.contentsOfDirectory(atPath: dir) else {
        return (false, false, false)
    }
    let siblings = entries.filter { $0.hasSuffix(".inc") }.sorted()
    guard let first = siblings.first,
        let bytes = try? ProjectFileStore.read(dir + "/" + first)
    else {
        return (false, false, false)
    }
    let crlf = bytes.range(of: Data([13, 10])) != nil
    var alignBeforeLabel = false
    for raw in ProjectFileStore.splitLines(bytes).lines {
        let text = String(decoding: raw.last == 13 ? raw.dropLast() : raw[...], as: UTF8.self)
            .trimmingCharacters(in: .whitespaces)
        if text.hasPrefix(".align") { alignBeforeLabel = true }
        if text.range(of: #"^(voicegroup\w+)::"#, options: .regularExpression) != nil {
            return (true, alignBeforeLabel, crlf)
        }
        if text.hasPrefix("voice_group ") { break }
    }
    return (false, alignBeforeLabel, crlf)
}

/// The voice lines copied out of a source file: the whole first declared
/// group, or the labeled section ending at the next `::` or `.align`.
fileprivate func copiedVoicegroupLines(_ content: Data, copySectionLabel: String) -> [Data] {
    let decl = try? NSRegularExpression(pattern: #"^\s*(voice_group\s+\w+|voicegroup\w+::)"#)
    var body: [Data] = []
    var copying = false
    for raw in ProjectFileStore.splitLines(content).lines {
        let line = raw.last == 13 ? raw.dropLast() : raw[...]
        let text = String(decoding: line, as: UTF8.self).trimmingCharacters(in: .whitespaces)
        if !copying {
            if copySectionLabel.isEmpty {
                let range = NSRange(text.startIndex..<text.endIndex, in: text)
                copying = decl?.firstMatch(in: text, range: range) != nil
            } else {
                copying = text.hasPrefix(copySectionLabel + "::")
            }
            continue
        }
        if !copySectionLabel.isEmpty {
            let hitsBoundary = text.contains("::") && !text.hasPrefix("::")
            if text.hasPrefix(".align") || hitsBoundary { break }
        }
        body.append(Data(line))
    }
    while let last = body.last,
        String(decoding: last, as: UTF8.self).trimmingCharacters(in: .whitespaces).isEmpty
    {
        body.removeLast()
    }
    return body
}

/// Leading spaces and tabs of a raw line, mirroring the fork's leadingWs.
fileprivate func leadingWhitespace(_ raw: Data) -> Data {
    var end = raw.startIndex
    while end < raw.endIndex, raw[end] == 32 || raw[end] == 9 {
        end = raw.index(after: end)
    }
    return Data(raw[..<end])
}

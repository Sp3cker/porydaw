import Foundation

/// A voicegroup source, registration, or rollback failure.
public struct VoicegroupCreateError: Error, LocalizedError {
    let message: String

    public var errorDescription: String? { message }
}


extension VoicegroupSource {
    private static let bankDirectory = "sound/voicegroups/"

    private static func bankBasename(_ argument: String) -> String {
        String(argument.drop(while: { $0 == "_" }))
    }

    private static func existingBankArguments(checking symbols: Set<String>, projectRoot: String) throws -> [String] {
        let arguments = catalogScan(projectRoot).groupArgs
        for argument in arguments {
            let symbol = "voicegroup" + argument
            if symbols.contains(symbol) {
                throw VoicegroupCreateError(message: "\(symbol) already exists.")
            }
        }
        return arguments
    }

    /// Whether a name can safely form a new voicegroup symbol and standalone file name.
    public static func isValidVoicegroupName(name: String) -> Bool {
        guard let first = name.utf8.first, (65...90).contains(first) || (97...122).contains(first) else { return false }
        return name.utf8.count < 245 && name.utf8.allSatisfy(AsmLine.isWord)
    }

    /// Creates and registers `sound/voicegroups/<name>.inc`, copying source voices or using the blank template.
    public static func createVoicegroup(
        projectRoot: String, name: String,
        copyFromFile: String, copySectionLabel: String
    ) throws {
        guard isValidVoicegroupName(name: name) else {
            throw VoicegroupCreateError(message: "Invalid voicegroup name: \(name).")
        }
        let relative = bankDirectory + name + ".inc"
        let registration = VoicegroupRegistration(projectRoot: projectRoot)
        let target = try registration.targetPath(relative, creating: true)
        let argument = "_" + name
        let symbols: Set<String> = ["voicegroup" + argument]
        let arguments = try existingBankArguments(checking: symbols, projectRoot: projectRoot)
        let locator = VoicegroupLocator(layout: ProjectLayout(projectRoot: projectRoot))
        if arguments.contains(where: { bankBasename($0) == name }) || locator.locate(voicegroupArg: argument) != nil {
            throw VoicegroupCreateError(message: "\(name) already exists as a voicegroup file or alias.")
        }
        let plan = try registration.prepare(relative, checking: symbols)
        let style: (labelStyle: Bool, alignBeforeLabel: Bool, crlf: Bool)
        switch plan.syntax {
        case .legacyLabel(let crlf):
            style = (true, true, crlf)
        case .matchSiblings:
            let dir = URL(filePath: target).deletingLastPathComponent().path
            style = siblingHeaderStyle(dir: dir)
        }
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
        try registration.checkDependencies(.init(path: target, bytes: [UInt8](out)))
        try registration.publishBank(out, to: target, registration: plan.edit)
    }

    /// Registers a pre-existing standalone source without rewriting the bank file.
    public static func registerVoicegroup(projectRoot: String, name: String) throws {
        guard isValidVoicegroupName(name: name) else {
            throw VoicegroupCreateError(message: "Invalid voicegroup name: \(name).")
        }
        let relative = bankDirectory + name + ".inc"
        let registration = VoicegroupRegistration(projectRoot: projectRoot)
        let target = try registration.targetPath(relative, creating: false)
        guard NativeFileSystem.kind(target) == .regular else {
            throw ProjectFileStoreError.cannotRead(path: target)
        }
        let bytes = try VoicegroupText.read(target)
        let declarations = try importDeclarations(in: bytes)
        guard declarations.count == 1, declarations.first?.symbol == "voicegroup_" + name else {
            throw VoicegroupCreateError(message: "\(target) must declare the standalone voicegroup \(name).")
        }
        try registration.checkDependencies(.init(path: target, bytes: bytes))
        try registration.prepare(relative).edit.publish()
    }

    /// Removes assembly registrations before deleting a per-file voicegroup source.
    public static func removeRegisteredVoicegroup(projectRoot: String, name: String) throws {
        guard !name.isEmpty, name.utf8.allSatisfy(AsmLine.isWord) else {
            throw VoicegroupCreateError(message: "Invalid voicegroup name: \(name).")
        }
        try VoicegroupRegistration(projectRoot: projectRoot).remove(bankDirectory + name + ".inc")
    }

    /// Copies an assembly voicegroup source byte-for-byte and registers it once.
    /// - Returns: The new project-relative include path.
    public static func importVoicegroup(projectRoot: String, source: URL) throws -> String {
        guard source.isFileURL, ["inc", "s"].contains(source.pathExtension.lowercased()) else {
            throw VoicegroupCreateError(message: "Choose a voicegroup .inc or .s file.")
        }
        guard NativeFileSystem.kind(source.path) == .regular else {
            throw ProjectFileStoreError.cannotRead(path: source.path)
        }
        let bytes = try VoicegroupText.read(source.path)
        let groups = try importDeclarations(in: bytes)
        guard !groups.isEmpty else {
            throw VoicegroupCreateError(message: "The file must declare a voicegroup.")
        }
        let symbols = Set(groups.map(\.symbol))
        let existingArguments = try existingBankArguments(checking: symbols, projectRoot: projectRoot)
        let filename: String
        if groups.count == 1, let group = groups.first {
            let argument = String(group.symbol.dropFirst("voicegroup".count))
            let base = bankBasename(argument)
            guard !base.isEmpty else { throw VoicegroupCreateError(message: "The voicegroup declaration has no name.") }
            let locator = VoicegroupLocator(layout: ProjectLayout(projectRoot: projectRoot))
            let existing = locator.locate(voicegroupArg: argument)
            if let existing {
                let declarations = try VoicegroupText.read(existing.filePath)
                if declarationLabels(in: declarations).contains(group.symbol) {
                    throw VoicegroupCreateError(message: "\(group.symbol) already exists.")
                }
            }
            let shadowsExisting = existing != nil || existingArguments.contains { bankBasename($0) == base }
            filename = shadowsExisting ? importedFilename(source) : base
        } else {
            filename = importedFilename(source)
        }
        let relative = bankDirectory + filename + ".inc"
        let registration = VoicegroupRegistration(projectRoot: projectRoot)
        let assembly = VoicegroupRegistration.Assembly(path: source.path, bytes: bytes)
        try registration.checkDependencies(assembly)
        let target = try registration.targetPath(relative, creating: true)
        let plan = try registration.prepare(relative, checking: symbols, includes: assembly.includes.values.sorted())
        try registration.publishBank(Data(bytes), to: target, registration: plan.edit)
        return relative
    }

    private static func importedFilename(_ source: URL) -> String {
        let stem = source.deletingPathExtension().lastPathComponent.utf8.prefix(220)
        // A hyphen keeps this file out of the legacy filename probes.
        return "import-" + String(decoding: stem.map { AsmLine.isWord($0) ? $0 : 95 }, as: UTF8.self)
    }
}

/// Detects the sibling header style from the first `*.inc` by name.
fileprivate func siblingHeaderStyle(dir: String) -> (labelStyle: Bool, alignBeforeLabel: Bool, crlf: Bool) {
    guard let entries = try? FileManager.default.contentsOfDirectory(atPath: dir) else {
        return (false, false, false)
    }
    let siblings = entries.filter { $0.hasSuffix(".inc") && !$0.hasPrefix("import-") }.sorted()
    guard let first = siblings.first,
        let bytes = try? VoicegroupText.read(dir + "/" + first)
    else {
        return (false, false, false)
    }
    let crlf = bytes.indices.dropFirst().contains { bytes[$0 - 1] == 13 && bytes[$0] == 10 }
    var alignBeforeLabel = false
    for raw in bytes.split(separator: 10) {
        let text = raw[VoicegroupSource.contentBounds(raw)]
        if text.starts(with: VoicegroupSource.alignPrefix) { alignBeforeLabel = true }
        if let label = VoicegroupSource.sectionLabel(in: text), label.starts(with: "voicegroup".utf8) {
            return (true, alignBeforeLabel, crlf)
        }
        if VoicegroupSource.header(in: text) != nil { break }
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


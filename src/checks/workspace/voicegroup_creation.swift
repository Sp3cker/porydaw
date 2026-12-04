import Foundation
import PorydawVoicegroup
import PorydawCore
import PorydawCoreCheckNative
import PorydawDocument
import PorydawVoicegroupNative
import PorydawPlayback

// New Voicegroup at the service/file level: the per-file copy loads with the source voices,
// the hub grows one include line, and collisions refuse without touching bytes.

@MainActor
internal func runVoicegroupCreationChecks(_ report: CheckReport, fixtureRoot: String) {
    let projectDir = stageTestProject(in: fixtureRoot, projectName: "swiftcore-voicegroup-create")
    let seedRelative = "sound/voicegroups/seed_src.inc"
    let seedBytes = Data(
        """
        .align 2
        voice_group seed_src
        \tvoice_square_1 60, 0, 0, 2, 0, 0, 15, 0
        \tvoice_square_2 60, 0, 1, 3, 2, 11, 4
        \tvoice_noise 60, 0, 1, 2, 2, 10, 3

        """.utf8)
    do {
        try seedBytes.write(to: URL(fileURLWithPath: projectDir).appendingPathComponent(seedRelative))
    } catch {
        report.fail("voicegroupsourceediting/fixture", "copy-source seed failed: \(error)")
        return
    }
    let service = ProjectService()
    do {
        try runBlocking { try await service.open(root: projectDir) }
    } catch {
        report.fail("voicegroupsourceediting/fixture", "project open failed: \(error)")
        return
    }
    let hubURL = URL(fileURLWithPath: projectDir).appendingPathComponent("sound/voice_groups.inc")
    let hubBefore: Data
    do {
        hubBefore = try Data(contentsOf: hubURL)
    } catch {
        report.fail("voicegroupsourceediting/fixture", "hub read failed: \(error)")
        return
    }
    let createdURL = URL(fileURLWithPath: projectDir)
        .appendingPathComponent("sound/voicegroups/qtest_copy.inc")
    do {
        try runBlocking {
            try await service.createVoicegroup(
                name: "qtest_copy", copyFromFile: seedRelative,
                copySectionLabel: "")
        }
    } catch {
        report.fail("voicegroupsourceediting/A086", "creation failed: \(error)")
        return
    }
    var expectedCreated = Data("voice_group qtest_copy\n".utf8)
    expectedCreated += seedBytes.dropFirst("voice_group seed_src\n".utf8.count + ".align 2\n".utf8.count)
    let createdBytes = (try? Data(contentsOf: createdURL)) ?? Data()
    report.expect(
        createdBytes == expectedCreated, cppID: "voicegroupsourceediting/A086",
        message: "A086: createVoicegroup writes the per-file copy with the source voices")
    let hubAfterCreate = (try? Data(contentsOf: hubURL)) ?? Data()
    let includeLine = Data(".include \"sound/voicegroups/qtest_copy.inc\"".utf8)
    let includeCount = hubAfterCreate.split(separator: 10).filter {
        $0.contains(includeLine)
    }.count
    report.expect(
        includeCount == 1, cppID: "voicegroupsourceediting/A087",
        message: "A087: appendIncludeLine adds exactly one hub include for the created group")
    guard let created = creationLoad(root: projectDir, name: "qtest_copy"),
        let source = creationLoad(root: projectDir, name: "seed_src")
    else {
        report.fail("voicegroupsourceediting/A088", "native loader did not resolve the created group")
        return
    }
    defer {
        voicegroup_free(created)
        voicegroup_free(source)
    }
    let namesMatch = (0..<3).allSatisfy {
        creationVoiceName(created, $0) == creationVoiceName(source, $0)
    }
    let typesMatch =
        creationTone(created, 0).type == creationTone(source, 0).type
        && creationTone(created, 0).type != 0
    report.expect(
        namesMatch && typesMatch, cppID: "voicegroupsourceediting/A089",
        message: "A089: the created slots keep the source voices with their parsed names")
    let tonesMatch = (0..<3).allSatisfy {
        creationSameTone(creationTone(created, $0), creationTone(source, $0))
    }
    report.expect(
        tonesMatch, cppID: "voicegroupsourceediting/A090",
        message: "A090: the created tones equal the source bank's resolved tones")
    do {
        let args = try runBlocking { try await service.voicegroupArgs() }
        report.expect(
            args.contains("_qtest_copy"), cppID: "voicegroupsourceediting/A091",
            message: "A091: voicegroupArgs publishes the created _qtest_copy arg")
    } catch {
        report.fail("voicegroupsourceediting/A091", "voicegroupArgs failed: \(error)")
    }
    report.expect(
        creationLineCount(hubAfterCreate) == creationLineCount(hubBefore) + 1,
        cppID: "voicegroupsourceediting/A092",
        message: "A092: the hub gains exactly one line for the created group")

    let strayRelative = "sound/voicegroups/qtest_stray.inc"
    let strayBytes = Data("do not overwrite this voicegroup stray".utf8)
    let strayURL = URL(fileURLWithPath: projectDir).appendingPathComponent(strayRelative)
    do {
        try strayBytes.write(to: strayURL)
    } catch {
        report.fail("voicegroupsourceediting/fixture", "stray seed failed: \(error)")
        return
    }
    let argsBeforeCollision = (try? runBlocking { try await service.voicegroupArgs() }) ?? []
    var refusal: ProjectServiceError?
    do {
        try runBlocking {
            try await service.createVoicegroup(name: "qtest_stray", copyFromFile: "", copySectionLabel: "")
        }
    } catch {
        refusal = error as? ProjectServiceError
    }
    let collisionID = "swiftcore/VoicegroupCreation::collisionRefusesLeavingStray"
    let typedRefusal: Bool
    if case .operationFailed? = refusal { typedRefusal = true } else { typedRefusal = false }
    report.expect(
        typedRefusal, cppID: collisionID,
        message: "the colliding create returns a typed project command failure")
    let refusalMessage: String
    if case let .operationFailed(message)? = refusal { refusalMessage = message } else { refusalMessage = "" }
    report.expect(
        !refusalMessage.isEmpty && refusalMessage.contains("qtest_stray"), cppID: collisionID,
        message: "the collision failure names its voicegroup in a nonempty message")
    let preservedStray = (try? Data(contentsOf: strayURL)) ?? Data()
    report.expect(
        preservedStray == strayBytes, cppID: collisionID,
        message: "the refusal preserves every byte of the independently seeded stray")
    let hubAfterCollision = (try? Data(contentsOf: hubURL)) ?? Data()
    report.expect(
        hubAfterCollision == hubAfterCreate, cppID: collisionID,
        message: "the refusal leaves the hub bytes untouched")
    let argsAfterCollision = (try? runBlocking { try await service.voicegroupArgs() }) ?? []
    report.expect(
        argsAfterCollision == argsBeforeCollision, cppID: collisionID,
        message: "the refusal leaves the voicegroup catalog unchanged")
    runVoicegroupImportChecks(report, fixtureRoot: fixtureRoot)
}

private func creationLoad(root: String, name: String) -> UnsafeMutablePointer<LoadedVoiceGroup>? {
    root.withCString { rootPath in
        name.withCString { loadName in voicegroup_load(rootPath, loadName, nil) }
    }
}

private func creationTone(_ bank: UnsafeMutablePointer<LoadedVoiceGroup>, _ slot: Int) -> ToneData {
    withUnsafePointer(to: &bank.pointee.voices) {
        $0.withMemoryRebound(to: ToneData.self, capacity: 128) { $0[slot] }
    }
}

private func creationVoiceName(_ bank: UnsafeMutablePointer<LoadedVoiceGroup>, _ slot: Int) -> String {
    withUnsafePointer(to: &bank.pointee.voiceNames) {
        $0.withMemoryRebound(to: CChar.self, capacity: 128 * Int(VG_VOICE_NAME_LEN)) {
            String(cString: $0.advanced(by: slot * Int(VG_VOICE_NAME_LEN)))
        }
    }
}

private func creationSameTone(_ actual: ToneData, _ expected: ToneData) -> Bool {
    actual.type == expected.type && actual.key == expected.key
        && actual.length == expected.length && actual.panSweep == expected.panSweep
        && actual.attack == expected.attack && actual.decay == expected.decay
        && actual.sustain == expected.sustain && actual.release == expected.release
}

private func creationLineCount(_ bytes: Data) -> Int {
    bytes.split(separator: 10, omittingEmptySubsequences: false).count
}

@MainActor
private func runVoicegroupSplitRegistrationChecks(_ report: CheckReport, fixtureRoot: String) {
    let id = "swiftcore/VoicegroupImport::splitContinuation"
    let project = stageTestProject(in: fixtureRoot, projectName: "swiftcore-voicegroup-split-registration")
    let first = "sound/bank_fragments/split_head.inc"
    let tail = "sound/voicegroups/split_tail.inc"
    let parent = "sound/voicegroups/test_vg.inc"
    let source = URL(filePath: fixtureRoot + "/split voicegroup.s")

    func loadChildren() throws -> [Int32]? {
        let fresh = ProjectService()
        return try runBlocking {
            try await fresh.open(root: project)
            let bank = try await fresh.loadBank(voicegroupArg: "_test_vg")
            return bank.lease.subvoiceMacros(at: 0)
        }
    }

    do {
        try ProjectFileStore.mkpath(project + "/sound/bank_fragments")
        try ProjectFileStore.write(
            project + "/" + first,
            data: Data("voice_group split_head\n\tvoice_square_2 60, 0, 1, 3, 2, 11, 4\n".utf8))
        try ProjectFileStore.write(
            project + "/" + tail,
            data: Data("voicegroup_split_tail::\n\tvoice_noise 62, 0, 1, 2, 2, 10, 3\n".utf8))
        try ProjectFileStore.write(
            project + "/" + parent,
            data: Data("voicegroup_test_vg::\n\tvoice_keysplit_all split_head\n".utf8))
        let hub = """
            .include "asm/macros/m4a.inc"
            .include "\(first)"
            .include "\(tail)"
            .include "\(parent)"
            """
        try ProjectFileStore.write(project + "/sound/voice_groups.inc", data: Data(hub.utf8))
        let before = try loadChildren()
        report.expect(
            before?.count == 128 && before?[0] == BankVoiceMacro.square2 && before?[1] == BankVoiceMacro.noise,
            cppID: id, message: "the original subgroup takes its first two keys from different fragments")

        let service = ProjectService()
        try runBlocking { try await service.open(root: project) }
        try Data("voicegroup_z_split_import::\n\tvoice_square_1 60, 0, 2, 2, 2, 3, 12, 4\n".utf8)
            .write(to: source)
        let imported = try runBlocking { try await service.importVoicegroup(source: source) }
        let afterImport = try loadChildren()
        report.expectEqual(
            expected: before, actual: afterImport, cppID: id,
            what: "import preserves all resolved subgroup keys from a fresh load")

        try runBlocking {
            try await service.createVoicegroup(name: "z_split_created", copyFromFile: first, copySectionLabel: "")
        }
        let afterCreate = try loadChildren()
        report.expectEqual(
            expected: afterImport, actual: afterCreate, cppID: id,
            what: "create also preserves all resolved subgroup keys from a fresh load")
        let registered = try ProjectFileStore.read(project + "/sound/voice_groups.inc")
        let beforeFirst = String(decoding: registered, as: UTF8.self)
            .components(separatedBy: ".include \"\(first)\"").first
        report.expect(
            beforeFirst?.contains(".include \"\(imported)\"") == true
                && beforeFirst?.contains(".include \"sound/voicegroups/z_split_created.inc\"") == true,
            cppID: id, message: "both new banks are registered ahead of the noncanonical first fragment")
    } catch {
        report.fail(id, "split registration scenario failed: \(error)")
    }
}

@MainActor
private func runVoicegroupMonolithicImportChecks(_ report: CheckReport, fixtureRoot: String) {
    let id = "swiftcore/VoicegroupImport::monolithic"
    let project = stageTestProject(in: fixtureRoot, projectName: "swiftcore-voicegroup-monolithic")
    let dir = project + "/sound/voicegroups"
    let source = URL(filePath: fixtureRoot + "/external FireRed voicegroups.s")
    let hub = project + "/sound/voice_groups.inc"
    let parent = project + "/data/sound_data.s"
    let hubBytes = Data(
        """
        voicegroup030::
            voice_noise 60, 0, 1, 2, 2, 10, 3
        voicegroup031::
            voice_square_1 60, 0, 2, 2, 2, 3, 12, 4
        .include "sound/cry_tables_original.inc"

        """.utf8)
    let hubInclude = "\t.include \"sound/voice_groups.inc\"\n"
    let parentText = """
        \t.include "asm/macros.inc"
        \t.include "asm/macros/m4a.inc"
        \t.section .rodata
        \(hubInclude)\t.include "sound/song_table.inc"

        """
    let parentBytes = Data(parentText.utf8)
    let sourceText = """
        @ Preserved external source.
        \t.align 2
        voicegroup900::
            voice_keysplit_all voicegroup_child901
        voicegroup_child901::
            voice_square_2 61, 0, 1, 3, 2, 11, 4
        voicegroup902::
            voice_noise 62, 0, 1, 2, 2, 10, 3
        voicegroup_902::
            voice_square_1 63, 0, 2, 2, 2, 3, 12, 4
        \t.include "sound/cry_tables.inc"

        """
    do {
        try ProjectFileStore.remove(dir)
        try ProjectFileStore.mkpath(project + "/data")
        try ProjectFileStore.mkpath(project + "/asm/macros")
        try ProjectFileStore.write(project + "/asm/macros.inc", data: Data("@ setup\n".utf8))
        try ProjectFileStore.write(project + "/asm/macros/m4a.inc", data: Data("@ M4A macros\n".utf8))
        try ProjectFileStore.write(project + "/sound/cry_tables.inc", data: Data("@ optional nested data\n".utf8))
        try ProjectFileStore.write(project + "/sound/cry_tables_original.inc", data: Data("gCryTable::\n".utf8))
        try ProjectFileStore.write(hub, data: hubBytes)
        try ProjectFileStore.write(parent, data: parentBytes)
        let service = ProjectService()
        try runBlocking { try await service.open(root: project) }
        let originalArgs = try runBlocking { try await service.voicegroupArgs() }
        for (old, replacement, diagnosticToken) in [
            ("voicegroup902", "voicegroup030", "030"),
            ("sound/cry_tables.inc", "sound/missing_cry_tables.inc", "sound/missing_cry_tables.inc"),
            ("sound/cry_tables.inc", "sound/cry_tables_original.inc", "already included"),
        ] {
            let invalid = sourceText.replacingOccurrences(of: old, with: replacement)
            try Data(invalid.utf8).write(to: source)
            do {
                _ = try runBlocking { try await service.importVoicegroup(source: source) }
                report.fail(id, "import accepted invalid source containing \(replacement)")
            } catch ProjectServiceError.operationFailed(let message) {
                report.expect(
                    message.contains(diagnosticToken), cppID: id,
                    message: "refusal identifies the colliding secondary label or missing nested include")
            }
            let args = try runBlocking { try await service.voicegroupArgs() }
            let unchangedHub = try ProjectFileStore.read(hub)
            let unchangedParent = try ProjectFileStore.read(parent)
            report.expect(
                !ProjectFileStore.exists(dir) && unchangedHub == hubBytes
                    && unchangedParent == parentBytes && args == originalArgs,
                cppID: id, message: "preflight refusal leaves the absent target, hub, parent, and catalog untouched")
        }

        let sourceBytes = Data(sourceText.utf8)
        try sourceBytes.write(to: source)
        let relative = try runBlocking { try await service.importVoicegroup(source: source) }
        let imported = try ProjectFileStore.read(project + "/" + relative)
        let external = try Data(contentsOf: source)
        report.expect(
            relative.hasPrefix("sound/voicegroups/") && relative.hasSuffix(".inc")
                && imported == sourceBytes && external == sourceBytes,
            cppID: id, message: "import creates one per-file asset from the whole source without changing its bytes")
        let parentAfterImport = try ProjectFileStore.read(parent)
        let expectedParent = parentText.replacingOccurrences(
            of: hubInclude, with: "\t.include \"\(relative)\"\n" + hubInclude)
        let hubAfterImport = try ProjectFileStore.read(hub)
        report.expect(
            parentAfterImport == Data(expectedParent.utf8) && hubAfterImport == hubBytes,
            cppID: id, message: "the new include is after setup and before the untouched monolithic hub")

        let args = try runBlocking { try await service.voicegroupArgs() }
        for (arg, macro) in [
            ("900", BankVoiceMacro.keysplitAll), ("_child901", BankVoiceMacro.square2), ("902", BankVoiceMacro.noise),
            ("_902", BankVoiceMacro.square1),
        ] {
            let bank = try runBlocking { try await service.loadBank(voicegroupArg: arg) }
            report.expect(
                args.contains(arg) && bank.lease.id.sourceRelativePath == relative
                    && bank.lease.sectionLabel == "voicegroup" + arg
                    && bank.slots[0].voice?.macro == macro && bank.slots[1].voice == nil,
                cppID: id, message: "voicegroup\(arg) immediately resolves to its own section in the imported asset")
            if arg == "900" {
                let children = bank.lease.subvoiceMacros(at: 0)
                report.expect(
                    children?[0] == BankVoiceMacro.square2 && children?[1] == BankVoiceMacro.noise,
                    cppID: id, message: "the imported subgroup resolves its own key and continues into the next label")
            }
        }

        let createdName = "fire_red_created"
        try runBlocking {
            try await service.createVoicegroup(name: createdName, copyFromFile: "", copySectionLabel: "")
        }
        let created = try runBlocking { try await service.loadBank(voicegroupArg: "_" + createdName) }
        let createdPath = "sound/voicegroups/\(createdName).inc"
        let parentAfterCreate = try ProjectFileStore.read(parent)
        let hubAfterCreate = try ProjectFileStore.read(hub)
        let beforeHub = String(decoding: parentAfterCreate, as: UTF8.self).components(separatedBy: hubInclude).first
        report.expect(
            created.lease.id.sourceRelativePath == createdPath && hubAfterCreate == hubBytes
                && beforeHub?.contains(".include \"\(createdPath)\"") == true,
            cppID: id, message: "create registers its selectable bank in the same parent before the untouched hub")

        try VoicegroupSource.removeRegisteredVoicegroup(projectRoot: project, name: createdName)
        let parentAfterRemoval = try ProjectFileStore.read(parent)
        let hubAfterRemoval = try ProjectFileStore.read(hub)
        report.expect(
            !ProjectFileStore.exists(project + "/" + createdPath)
                && parentAfterRemoval == parentAfterImport && hubAfterRemoval == hubBytes,
            cppID: id, message: "removing the created bank restores the parent bytes and leaves the hub alone")
    } catch {
        report.fail(id, "monolithic registration scenario failed: \(error)")
    }
}

@MainActor
private func runVoicegroupAlternateIndexChecks(_ report: CheckReport, fixtureRoot: String) {
    let id = "swiftcore/VoicegroupImport"
    let project = stageTestProject(in: fixtureRoot, projectName: "swiftcore-voicegroup-import")
    let source = URL(filePath: fixtureRoot + "/external voicegroup.s")
    let sourceBytes = Data(
        ("@ original comment\r\nvoicegroup_imported_bank::\r\nvoice_group\timported_bank, 36\r\n"
            + "\tvoice_noise 60, 0, 1, 2, 2, 10, 3").utf8)
    let target = project + "/sound/voicegroups/imported_bank.inc"
    let hub = project + "/sound/voicegroups.inc"
    let hubBefore = "\t.include \"asm/macros/m4a.inc\"\r\n\t.include \"sound/voicegroups/test_vg.inc\""
    let service = ProjectService()
    do {
        try sourceBytes.write(to: source)
        try ProjectFileStore.remove(project + "/sound/voice_groups.inc")
        try ProjectFileStore.write(hub, data: Data(hubBefore.utf8))
        try runBlocking { try await service.open(root: project) }
        let relativePath = try runBlocking { try await service.importVoicegroup(source: source) }
        let copied = try ProjectFileStore.read(target)
        let original = try Data(contentsOf: source)
        report.expect(
            relativePath == "sound/voicegroups/imported_bank.inc" && copied == sourceBytes && original == sourceBytes,
            cppID: id, message: "a differently named external .s is copied byte-for-byte under its declared name")
        let registered = try ProjectFileStore.read(hub)
        let expectedHub = """
            \t.include "asm/macros/m4a.inc"\r
            \t.include "sound/voicegroups/imported_bank.inc"\r
            \t.include "sound/voicegroups/test_vg.inc"
            """
        report.expect(
            registered == Data(expectedHub.utf8), cppID: id,
            message: "the alternate index preserves CRLF, setup includes, and existing bank order")
        let args = try runBlocking { try await service.voicegroupArgs() }
        let bank = try runBlocking { try await service.loadBank(voicegroupArg: "_imported_bank") }
        report.expect(
            args.contains("_imported_bank") && bank.loadName == "imported_bank"
                && bank.lease.id.sourceRelativePath == relativePath
                && bank.slots[35].voice == nil && bank.slots[36].voice?.macro == BankVoiceMacro.noise
                && bank.slots[37].voice == nil,
            cppID: id, message: "the matching label and tabbed header make one selectable bank starting at program 36")

        let song = try runBlocking { try await service.openSong(label: "mus_session_test") }
        report.expect(
            song.config.voicegroupArgument == "_test_vg" && song.bank.loadName == "test_vg",
            cppID: id, message: "import leaves the existing song assigned to its original bank")

        let noise = "\tvoice_noise 60, 0, 1, 2, 2, 10, 3\n"
        let refusals: [(Data, String, String?)] = [
            (sourceBytes, "an existing target", "imported_bank"),
            (
                Data(("voice_group macro_first\n" + noise + "voice_group macro_second\n" + noise).utf8),
                "multiple macro-only headers", nil
            ),
            (
                Data(("voicegroup_group_label::\nvoice_group group_header\n" + noise).utf8),
                "a mismatched label/header pair", nil
            ),
        ]
        for (invalid, reason, collisionName) in refusals {
            try invalid.write(to: source)
            do {
                _ = try runBlocking { try await service.importVoicegroup(source: source) }
                report.fail(id, "import accepted \(reason)")
            } catch ProjectServiceError.operationFailed(let message) {
                if let collisionName {
                    report.expect(
                        message.contains(collisionName), cppID: id, message: "refusal names the existing bank")
                }
            }
            let after = try runBlocking { try await service.voicegroupArgs() }
            let preservedTarget = try ProjectFileStore.read(target)
            let preservedHub = try ProjectFileStore.read(hub)
            report.expect(
                after == args && preservedTarget == sourceBytes && preservedHub == registered,
                cppID: id, message: "refusing \(reason) leaves the bank, include index, and catalog unchanged")
        }

        try ProjectFileStore.remove(hub)
        try ProjectFileStore.mkpath(hub)
        let dir = project + "/sound/voicegroups"
        let untouchedStamp = Date(timeIntervalSince1970: 1_000_000_000)
        let fileManager = FileManager.default
        try fileManager.setAttributes([.modificationDate: untouchedStamp], ofItemAtPath: dir)
        try Data("voicegroup_failed_registration::\n\tvoice_noise 60, 0, 1, 2, 2, 10, 3\n".utf8)
            .write(to: source)
        do {
            _ = try runBlocking { try await service.importVoicegroup(source: source) }
            report.fail(id, "import accepted a directory as its include index")
        } catch ProjectServiceError.operationFailed(let message) {
            report.expect(message.contains("voicegroups.inc"), cppID: id, message: "preflight identifies the bad index")
        }
        let attributes = try fileManager.attributesOfItem(atPath: dir)
        let hubEntries = try fileManager.contentsOfDirectory(atPath: hub)
        report.expect(
            attributes[.modificationDate] as? Date == untouchedStamp && hubEntries.isEmpty
                && !ProjectFileStore.exists(dir + "/failed_registration.inc"),
            cppID: id, message: "a bad index is refused before even a temporary bank is written")
    } catch {
        report.fail(id, "voicegroup import scenario failed: \(error)")
    }
}

@MainActor
private func runVoicegroupImportChecks(_ report: CheckReport, fixtureRoot: String) {
    runVoicegroupAlternateIndexChecks(report, fixtureRoot: fixtureRoot)
    runVoicegroupSplitRegistrationChecks(report, fixtureRoot: fixtureRoot)
    runVoicegroupMonolithicImportChecks(report, fixtureRoot: fixtureRoot)
}

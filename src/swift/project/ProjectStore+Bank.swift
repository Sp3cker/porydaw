import Foundation
import PorydawVoicegroup

extension ProjectStore {
    /// Loads a voicegroup by its song argument, publishing a lease over the memoized bank.
    /// - Parameter voicegroupArg: The song's `-G` argument; empty selects `_dummy`.
    /// - Returns: A lease with a detached copy of the voicegroup's slot publication.
    /// - Throws: `VoicegroupStoreError` if the project is not open or its bank cannot load.
    public func loadBank(voicegroupArg: String) async throws -> ProjectBankLease {
        guard let store = voicegroupStore else {
            throw VoicegroupStoreError.operationFailed("Project is not open.")
        }
        return adoptBankLease(view: try store.loadBank(voicegroupArg: voicegroupArg))
    }

    /// Creates and registers a bank, then refreshes discovery without replacing live banks.
    public func createVoicegroup(name: String, copyFromFile: String, copySectionLabel: String) throws {
        guard let store = voicegroupStore else {
            throw VoicegroupStoreError.operationFailed("Project is not open.")
        }
        let copyPath = copyFromFile.isEmpty ? "" : projectRoot + "/" + copyFromFile
        try VoicegroupSource.createVoicegroup(
            projectRoot: projectRoot, name: name, copyFromFile: copyPath, copySectionLabel: copySectionLabel)
        store.refreshLocations()
    }

    /// Imports a file and refreshes bank discovery before another store operation can run.
    public func importVoicegroup(source: URL) throws -> String {
        guard let store = voicegroupStore else {
            throw VoicegroupStoreError.operationFailed("Project is not open.")
        }
        let path = try VoicegroupSource.importVoicegroup(projectRoot: projectRoot, source: source)
        store.refreshLocations()
        return path
    }

    /// Restores one loaded bank from disk without losing other groups' staged edits.
    public func discardVoicegroup(lease: ProjectBankLease) async throws -> ProjectBankLease {
        guard lease.publicationOwner == publicationOwner, let store = voicegroupStore else {
            throw VoicegroupStoreError.operationFailed("Project is not open.")
        }
        return adoptBankLease(view: try store.discardVoicegroup(id: lease.id))
    }

    /// Pins the published bank through ARC; edits adopt leases through the same path.
    func adoptBankLease(view: LoadedBankView) -> ProjectBankLease {
        publicationRevision += 1
        return ProjectBankLease(
            bank: view.bank, view: view,
            publicationOwner: publicationOwner,
            publicationRevision: publicationRevision)
    }
}

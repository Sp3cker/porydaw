import Foundation
import PorydawDocument

@MainActor
extension ApplicationSession {
    func requestVoicegroupImport(fileURL: String) {
        guard let service = catalogService, !isDisposed, !isReplacingProject, !songTabs.isClosingAll else { return }
        guard let source = URL(string: fileURL), source.isFileURL else {
            publishOperationFailure(message: "Choose a local voicegroup file.")
            return
        }
        voiceList.cancelNewVoicegroup()
        Task { [weak self] in
            let path: String
            do {
                path = try await service.importVoicegroup(source: source)
            } catch {
                guard let self, self.catalogService === service, !self.isDisposed else { return }
                self.publishOperationFailure(message: "Voicegroup import failed: \(Self.voicegroupFailureText(error))")
                return
            }
            guard let self, self.catalogService === service, !self.isDisposed else { return }
            do {
                guard try await self.refreshVoicegroupCatalog(from: service) else { return }
                self.publishStatusMessage(message: "Imported \(path).")
            } catch {
                guard self.catalogService === service, !self.isDisposed else { return }
                self.publishOperationFailure(
                    message:
                        "Imported \(path), but the voicegroup list could not refresh: \(Self.voicegroupFailureText(error))"
                )
            }
        }
    }

    /// Refreshes the project's catalog without disturbing live banks or song bindings.
    /// - Returns: Whether a successful scan is live or superseded by a newer successful scan.
    @discardableResult
    public func refreshVoicegroupCatalog() async -> Bool {
        guard let service = catalogService else { return false }
        do {
            return try await refreshVoicegroupCatalog(from: service)
        } catch {
            guard catalogService === service, !isDisposed else { return false }
            publishStatusMessage(message: Self.voicegroupFailureText(error))
            return false
        }
    }

    private func refreshVoicegroupCatalog(from service: ProjectService) async throws -> Bool {
        guard catalogService === service, !isDisposed else { return false }
        catalogRefreshIssued += 1
        let generation = catalogRefreshIssued
        do {
            let catalog = try await service.voicegroupCatalog()
            guard catalogService === service, !isDisposed else { return false }
            if generation > catalogRefreshApplied {
                installVoicegroupCatalog(catalog)
                catalogRefreshApplied = generation
                voiceList.catalogRevision += 1
                onVoicegroupCatalogChanged?()
            }
            return true
        } catch {
            guard catalogService === service, !isDisposed else { return false }
            if generation < catalogRefreshApplied { return true }
            throw error
        }
    }

    private static func voicegroupFailureText(_ error: any Error) -> String {
        if case ProjectServiceError.operationFailed(let reason) = error { return reason }
        return String(describing: error)
    }

    func resetVoicegroupCatalog() {
        settingsVoicegroups = []
        voiceList.setVoicegroupChoices([])
        voiceList.sampleChoices = []
        voiceList.waveSymbols = []
        voiceList.drumkitSymbols = []
        voiceList.keysplitTables = [:]
        voiceList.synthChoices = []
        voiceList.synthDefinitions = [:]
        voiceList.synthSymbols = []
        voiceList.canMintSynths = false
        voiceList.adsrDefaults = VoiceListAdsrDefaults()
        voiceList.catalogRevision += 1
        onVoicegroupCatalogChanged?()
    }

    private func installVoicegroupCatalog(_ catalog: VoicegroupCatalog) {
        settingsVoicegroups = catalog.groupArgs
        voiceList.setVoicegroupChoices(catalog.groupArgs)
        voiceList.sampleChoices = catalog.samples
        voiceList.waveSymbols = catalog.waves
        voiceList.drumkitSymbols = catalog.drumkits
        voiceList.keysplitTables = catalog.keysplits
        voiceList.synthChoices = catalog.synths
        voiceList.canMintSynths = catalog.canMintSynths
        voiceList.adsrDefaults = catalog.defaults
        voiceList.synthDefinitions.merge(catalog.synthDefinitions) { _, saved in saved }
        voiceList.synthSymbols.formUnion(catalog.synths)
    }
}

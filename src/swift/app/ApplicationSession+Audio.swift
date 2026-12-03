import Foundation
import PorydawCore
import PorydawDocument
import PorydawProject
import PorydawPlayback
import QtBridge
import PorydawAppAudio
import PorydawAppCommands

enum AudioReadiness {
    case idle
    case preparing(Task<Void, Never>)
    case ready(NativeAudio)
    case failed(String)
}

@MainActor
extension ApplicationSession {
    func prepareAudio() {
        guard !isDisposed, case .idle = audioReadiness else { return }
        let factory = audioFactory
        let task = Task { @concurrent [weak self] in
            do {
                try Task.checkCancellation()
                let owner = try await factory()
                if let self {
                    await self.adoptPreparedAudio(owner)
                } else {
                    await owner.shutdown()
                }
            } catch {
                await self?.failAudioPreparation(error)
            }
        }
        audioReadiness = .preparing(task)
    }

    private func adoptPreparedAudio(_ owner: NativeAudio) async {
        guard !isDisposed, !Task.isCancelled else {
            await owner.shutdown()
            return
        }
        adoptAudio(owner)
    }

    private func failAudioPreparation(_ error: Error) {
        guard !isDisposed, !Task.isCancelled else { return }
        let message = String(describing: error)
        audioReadiness = .failed(message)
        publishLastSaveError(message)
    }

    func preparedAudio() async -> NativeAudio? {
        guard !isDisposed, !Task.isCancelled else { return nil }
        prepareAudio()
        await audioPreparationSettled()
        guard !isDisposed, !Task.isCancelled else { return nil }
        return audio
    }

    func audioPreparationSettled() async {
        if case .preparing(let task) = audioReadiness { await task.value }
    }

    private func adoptAudio(_ owner: NativeAudio) {
        owner.setEngineSettings(engineSettings, config: nil)
        audioReadiness = .ready(owner)
        transportBar.audioBecameReady(owner)
        polyphony.attach(audio: owner)
        virtualKeyboard.attach(audio: owner)
        // Transport, rebind and bank swaps cut keyboard voices; its keys let go with them.
        owner.onMainPreviewsCut = { [weak keyboard = virtualKeyboard] in keyboard?.releaseAll() }
    }

    func connectPolyphonyJump() {
        polyphony.onJump = { [weak self] tick, track, key, dpr in
            guard let viewport = self?.workspace?.viewport else { return }
            let session = viewport.session
            let previousNotes = session.selectedNoteOrder
            session.selectPrimaryTrack(track)
            guard
                let note = session.document.notes(in: track).last(where: {
                    $0.tick <= tick && Int($0.pitch) == key
                        && UInt64(tick) < UInt64($0.tick) + UInt64($0.duration)
                })
            else {
                session.setSelectedNotes(previousNotes)
                return
            }
            session.setSelectedNotes([note.id])
            _ = viewport.mutateCamera { $0.ensureKeyVisible(key) }
            session.editCursor = tick
            _ = viewport.mutateCamera { $0.ensureTickVisible(UInt64(tick), dpr: dpr) }
        }
    }

    func connectVoiceAudition() {
        voiceList.onAuditionVoice = { [weak self] (voice: Int, key: Int32, velocity: Int32) in
            guard let self, (0..<128).contains(voice), (0..<128).contains(key),
                (0..<128).contains(velocity)
            else { return }
            if velocity > 0 {
                guard self.voiceList.editingEnabled, let group = self.voiceList.voicegroup else { return }
                if self.selectedDocument == nil { self.audio?.updateVoicegroup(group.value.lease) }
            }
            self.audio?.previewVoice(
                program: UInt8(voice), key: UInt8(key),
                velocity: UInt8(velocity))
        }
        voiceList.onVoicegroupChangeRequested = { [weak self] arg in
            guard let self, let tab = self.songTabs.selectedPage else { return }
            let song = tab.workspace.session
            self.setEditingVoicegroup(enabled: false)
            Task { [weak self, weak song] in
                guard let song else { return }
                do {
                    try await song.selectVoicegroup(arg)
                } catch ProjectServiceError.operationFailed(let message) {
                    self?.publishLastSaveError(message)
                } catch {
                    self?.publishLastSaveError(String(describing: error))
                }
                if self?.selectedDocument === song {
                    self?.voiceList.refresh(from: song)
                }
            }
        }
        voiceList.onNewVoicegroupRequested = { [weak self] in
            self?.voiceList.presentNewVoicegroup()
        }
        voiceList.onVoicegroupImportRequested = { [weak self] (source: URL) in
            guard let self, let service = self.catalogService else { return }
            Task { [weak self] in
                do {
                    let path = try await service.importVoicegroup(source: source)
                    guard let self, self.catalogService === service, !self.isDisposed else { return }
                    guard await self.refreshVoicegroupCatalog(), self.catalogService === service, !self.isDisposed
                    else { return }
                    self.publishStatusMessage(message: "Imported \(path).")
                } catch {
                    guard let self, self.catalogService === service, !self.isDisposed else { return }
                    if case ProjectServiceError.operationFailed(let message) = error {
                        self.publishLastSaveError(message)
                    } else {
                        self.publishLastSaveError(String(describing: error))
                    }
                }
            }
        }
        voiceList.onNewVoicegroupFailed = { [weak self] message in
            self?.publishLastSaveError(message)
        }
        voiceList.onStatusMessage = { [weak self] message in
            self?.publishStatusMessage(message: message)
        }
        voiceList.onSaveRequested = { [weak self] in self?.requestSaveVoicegroup() }
        voiceList.onPickerSampleInfoRequested = { [weak self] in
            guard let self, let service = self.catalogService,
                let group = self.voiceList.voicegroup
            else { return }
            self.voiceList.pickerInfoRevision += 1
            let revision = self.voiceList.pickerInfoRevision
            self.voiceList.pickerSampleInfo = [:]
            Task { [weak self, weak group] in
                let info = await service.pickerSampleInfo()
                guard let self, let group, self.voiceList.voicegroup === group,
                    self.catalogService === service,
                    self.voiceList.pickerInfoRevision == revision
                else { return }
                self.voiceList.pickerSampleInfo = info
                self.voiceList.pickerInfoRevision += 1
            }
        }
        voiceList.onSampleAuditionRequested = {
            [weak self] (
                symbol: String, kind: VoiceListAuditionKind, adsr: VoiceListAdsr
            ) in
            guard let self, let service = self.catalogService,
                let group = self.voiceList.voicegroup, self.voiceList.editingEnabled, let audio = self.audio
            else { return }
            let lease = audio.beginSampleAudition(
                onEvent: { [weak self] (event: SampleAuditionEvent) in
                    switch event {
                    case .finished: self?.pickerAudition?.stop()
                    case .ended: self?.pickerAudition = nil
                    case .started: break
                    }
                })
            self.pickerAudition = lease
            Task { [weak self, weak group] in
                let sound = await service.pickerSound(symbol: symbol, kind: kind)
                guard lease.isCurrent else { return }
                guard let self, let group, self.voiceList.voicegroup === group,
                    self.voiceList.editingEnabled, self.catalogService === service,
                    !self.isDisposed, let sound
                else { lease.stop(); return }
                let chosen = AudioADSR(
                    attack: UInt8(truncatingIfNeeded: adsr.attack),
                    decay: UInt8(truncatingIfNeeded: adsr.decay),
                    sustain: UInt8(truncatingIfNeeded: adsr.sustain),
                    release: UInt8(truncatingIfNeeded: adsr.release))
                switch sound {
                case .sample(let bytes, let frequency, let loopStart, let looped, let toneKey, let envelope):
                    guard !bytes.isEmpty else { lease.stop(); return }
                    let envelope =
                        envelope.map { (values: (UInt8, UInt8, UInt8, UInt8)) -> AudioADSR in
                            AudioADSR(attack: values.0, decay: values.1, sustain: values.2, release: values.3)
                        } ?? chosen
                    lease.play { (id: SampleAuditionNoteID) -> SampleAuditionNote in
                        SampleAuditionNote(
                            id: id,
                            source: .pcm(samples: bytes, frequency: frequency, loopStart: loopStart, looped: looped),
                            key: 60, adsr: envelope, toneKey: toneKey)
                    }
                case .wave(let bytes, let envelope):
                    let envelope =
                        envelope.map { (values: (UInt8, UInt8, UInt8, UInt8)) -> AudioADSR in
                            AudioADSR(attack: values.0, decay: values.1, sustain: values.2, release: values.3)
                        } ?? chosen
                    lease.play { (id: SampleAuditionNoteID) -> SampleAuditionNote in
                        SampleAuditionNote(id: id, source: .wave16(bytes), key: 60, adsr: envelope, toneKey: 60)
                    }
                }
            }
        }
        voiceList.onSampleAuditionStopRequested = { [weak self] in
            self?.pickerAudition?.stop()
        }
    }

    func playImpl() {
        guard let audio, audio.requestedSongLoaded else { return }
        if audio.requestedTransport == AudioTransportState.stopped.rawValue,
            let session = workspace?.session
        {
            publishSeek(tick: session.editCursor, timeline: session.timeline, startPlayback: true)
            transportBar.refresh()
        } else {
            audio.play()
            refreshTransportPresentation()
        }
    }

    func playPauseImpl() {
        if let arpeggiator = workspace?.arpeggiator, arpeggiator.isOpen {
            arpeggiator.toggleAudition()
            return
        }
        guard let audio, audio.requestedSongLoaded else { return }
        if audio.requestedTransport == SharedPlayheadPolicy.playingTransport {
            audio.pause()
            refreshTransportPresentation()
        } else if let session = workspace?.session {
            publishSeek(tick: session.editCursor, timeline: session.timeline, startPlayback: true)
            transportBar.refresh()
        } else {
            transportBar.refresh()
        }
    }

    func stopImpl() {
        audio?.stop()
        // The accepted stop request presents its rewind target immediately;
        // the audio callback remains authoritative once it adopts the stop.
        refreshTransportPresentation()
    }

    func goToStartImpl() {
        guard let workspace else { return }
        let session = workspace.session
        session.editCursor = 0
        _ = workspace.viewport.mutateCamera { $0.setHScroll($0.snapshot.minHScroll) }
        if let audio, audio.requestedSongLoaded,
            audio.requestedTransport != AudioTransportState.stopped.rawValue
        {
            publishSeek(tick: 0, timeline: session.timeline, startPlayback: false)
        } else {
            playhead.refreshImmediate()
        }
        transportBar.refresh()
    }

    func publishSeek(tick: Tick, timeline: PlaybackTimeline, startPlayback: Bool) {
        guard let audio else { return }
        let target = timeline.sample(for: tick)
        audio.seek(sample: target)
        if startPlayback {
            audio.play()
        }
        playhead.observe(sample: target, transport: audio.requestedTransport)
    }

    /// Fork commitEditCursor egress: commits seek paused/playing playback to
    /// the cursor; stopped commits only move the cursor, background tabs never seek.
    func seekToTick(_ tick: Tick, in origin: DocumentWorkspace) {
        guard workspace === origin, let audio, audio.requestedSongLoaded,
            audio.requestedTransport != AudioTransportState.stopped.rawValue
        else { return }
        publishSeek(tick: tick, timeline: origin.session.timeline, startPlayback: false)
        transportBar.refresh()
    }

    private func refreshTransportPresentation() {
        playhead.refreshImmediate()
        transportBar.refresh()
    }

    func resyncTransportAfterEngineTransition() {
        guard let audio, audio.requestedSongLoaded else { return }
        guard transportBar.state != Int(audio.requestedTransport) + 1 else { return }
        refreshTransportPresentation()
    }
}

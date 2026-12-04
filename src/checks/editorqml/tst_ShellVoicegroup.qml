import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import QtTest
import PorydawApp
import ShellQmlCheck 1.0
import Porydaw.Ui

ShellVoicegroupSupport {
    SignalSpy { id: statusSpy; signalName: "statusTextChanged" }
    function test_128RowsSelectionAndAudition() {
        const controller = app.voiceListController()
        compare(findChild(panel, "voicegroupRows").count, 128)
        compare(controller.bankLoadName, "fixture_rich")
        const first = findChild(panel, "voicegroupRow_0")
        verify(first !== null, "bank row zero is mounted")
        tryVerify(function() { return first.title.indexOf("fixture_loop") >= 0 }, 5000,
                  "row zero publishes fixture_loop after the bank model update; got: " + first.title)
        compareRole(findChild(panel, "voicegroupSelector"), "body", "voicegroup selector")
        compareRole(findChild(panel, "voicegroupEditorNotice"), "body", "voice editor notice")
        compareRole(findChild(panel, "voicegroupVoiceHeader"),
                    "body", "voicegroup Voice header")
        compareRole(findChild(panel, "voicegroupTypeHeader"),
                    "body", "voicegroup Type header")
        compareRole(findChild(panel, "voicegroupAdsrHeader"),
                    "body", "voicegroup ADSR header")
        compareRole(findChild(panel, "voicegroupTitle_0"), "body", "used voice title")
        compareRole(findChild(panel, "voicegroupAdsr_0"), "body", "used voice ADSR")
        compare(first.used, true, "fixture row is an assigned voice")
        compare(findChild(panel, "voicegroupTitle_0").font.bold, false,
                "used voice row stays regular while retaining its accent tint")
        compare(first.color, Qt.tint(app.palette.windowBackground, "#22b4e4ee"),
                "assigned voice retains its themed accent tint")
        compare(first.height, Math.round(app.baseFontPx * 1.33),
                "voicegroup row height follows the session base")
        const cry = findChild(panel, "voicegroupRow_12")
        verify(cry !== null, "read-only cry slot is mounted")
        tryVerify(function() { return cry.title.indexOf("fixture_loop") >= 0 }, 5000,
                  "read-only cry row publishes its loaded symbol; got: " + cry.title)
        tryCompare(cry, "typeName", "Sample", 5000,
                   "native VOICE_CRY masks to the Sample type label")
        mousePress(first, first.width / 2, first.height / 2)
        compare(controller.currentSlot, 0)
        compare(controller.soundingVoice, 0)
        mouseRelease(first, first.width / 2, first.height / 2)
        compare(controller.soundingVoice, -1)
        controller.revealSlot(12)
        compare(controller.currentSlot, 12)
    }

    function test_zzzzLongVoicegroupDropdownStaysBelowField() {
        const shell = createFullShell()
        const session = shell.shellPresenter.session
        session.openProjectAndSong(bootstrap.projectRoot, "mus_route101")
        verify(waitForNative(function() { return session.songOpen }, 30000))
        const originalBank = session.voiceListController().bankLoadName
        const originalText = session.voiceListController().selectorText
        const dock = findChild(shell, "voicegroupPanel")
        const selector = findChild(dock, "voicegroupSelector")
        verify(dock && selector)
        const popup = findChild(selector, "voicegroupChoicesPopup")
        const list = findChild(selector, "voicegroupChoicesList")
        const dropdown = findChild(selector, "voicegroupDropdownButton")
        verify(popup && list && dropdown)
        const choices = []
        for (let index = 0; index < 160; ++index)
            choices.push({ name: "group_" + index })
        list.model = choices
        mouseClick(dropdown)
        tryCompare(popup, "opened", true)
        tryCompare(list, "count", choices.length)

        for (const windowHeight of [680, 560, 760]) {
            shell.height = windowHeight
            verify(waitForPolish(shell))
            tryVerify(function() {
                const fieldBottom = selector.mapToItem(null, 0, selector.height).y
                const popupTop = popup.background.mapToItem(null, 0, 0).y
                const dockBottom = dock.mapToItem(null, 0, dock.height).y
                return popup.opened && Math.abs(popupTop - fieldBottom) <= 1
                    && popupTop + popup.height <= dockBottom + 1
            }, 5000, "a long dropdown stays below its field and inside the dock after resizing")
        }

        verify(list.contentHeight > list.height, "the long catalog requires scrolling")
        list.positionViewAtEnd()
        tryCompare(list, "atYEnd", true)
        mouseClick(selector, selector.width / 4, selector.height / 2)
        tryCompare(popup, "opened", true)
        tryCompare(selector, "activeFocus", true)
        keyClick(Qt.Key_Escape)
        tryCompare(popup, "visible", false)
        compare(selector.text, originalText)
        compare(session.voiceListController().bankLoadName, originalBank,
                "canceling the long-list popup leaves the song assignment unchanged")
    }

    function test_searchVoicegroupWithDropdownOpen() {
        const controller = app.voiceListController()
        const selector = findChild(panel, "voicegroupSelector")
        verify(!!selector, "Object exists")
        const popup = findChild(selector, "voicegroupChoicesPopup")
        const list = findChild(selector, "voicegroupChoicesList")
        const dropdown = findChild(selector, "voicegroupDropdownButton")
        verify(popup && list && dropdown)
        const originalText = controller.selectorText
        const originalDirty = app.documentDirty
        const fullNames = ["fixture_alt", "fixture_bass", "fixture_drums_a",
                           "fixture_drums_b", "fixture_keys", "fixture_rich"]
        function compareChoices(names) {
            tryCompare(list, "count", names.length)
            for (let index = 0; index < names.length; ++index) {
                list.positionViewAtIndex(index, ListView.Contain)
                tryVerify(function() { return list.itemAtIndex(index) !== null })
                compare(list.itemAtIndex(index).text, names[index])
            }
        }
        function typeQuery(query) {
            selector.forceActiveFocus()
            selector.selectAll()
            for (const character of query)
                keyClick(character)
            compare(selector.text, query)
            compare(controller.selectorText, originalText)
            compare(controller.bankLoadName, "fixture_rich")
            compare(app.documentDirty, originalDirty)
            tryCompare(popup, "opened", true)
        }

        compare(controller.bankLoadName, "fixture_rich")
        mouseClick(dropdown)
        tryCompare(popup, "opened", true)
        compareChoices(fullNames)
        const fieldBottom = selector.mapToItem(null, 0, selector.height).y
        const popupTop = popup.background.mapToItem(null, 0, 0).y
        verify(popupTop >= fieldBottom,
               "the open list never covers the editable voicegroup name")
        typeQuery("DrUmS")
        compareChoices(["fixture_drums_a", "fixture_drums_b"])
        mouseClick(selector, selector.width / 4, selector.height / 2)
        tryCompare(popup, "opened", true)
        tryCompare(selector, "text", "DrUmS")
        tryCompare(selector, "activeFocus", true)

        selector.selectAll()
        keyClick(Qt.Key_Backspace)
        compare(selector.text, "")
        compareChoices(fullNames)
        compare(controller.bankLoadName, "fixture_rich")
        compare(app.documentDirty, originalDirty)
        typeQuery("no_such_voicegroup")
        compareChoices([])
        keyClick(Qt.Key_Escape)
        tryCompare(popup, "visible", false)
        compare(selector.text, originalText)
        compare(controller.selectorText, originalText)
        compare(controller.bankLoadName, "fixture_rich")
        compare(list.count, fullNames.length)
        compare(app.documentDirty, originalDirty)

        mouseClick(dropdown)
        tryCompare(popup, "opened", true)
        compareChoices(fullNames)
        typeQuery("aLt")
        compareChoices(["fixture_alt"])
        mouseClick(list.itemAtIndex(0))
        tryCompare(popup, "visible", false)
        verify(waitForNative(function() { return controller.bankLoadName === "fixture_alt" }, 15000),
               "clicking the filtered result assigns the chosen group")
        tryCompare(selector, "text", "fixture_alt")
        app.setEditingVoicegroup(false)
        app.requestUndo()
        verify(waitForNative(function() {
            return controller.bankLoadName === "fixture_rich"
                && controller.selectorText === originalText
        }, 15000), "the pointer assignment remains undoable")
        tryCompare(selector, "text", originalText)
        compare(app.documentDirty, originalDirty)

        typeQuery("AlT")
        compareChoices(["fixture_alt"])
        keyClick(Qt.Key_Down)
        compare(selector.activeFocus, true)
        compare(selector.text, "AlT")
        compare(list.currentItem.text, "fixture_alt")
        keyClick(Qt.Key_Return)
        tryCompare(popup, "visible", false)
        verify(waitForNative(function() { return controller.bankLoadName === "fixture_alt" }, 15000),
               "Enter assigns the highlighted filtered result")
        app.setEditingVoicegroup(false)
        app.requestUndo()
        verify(waitForNative(function() {
            return controller.bankLoadName === "fixture_rich"
                && controller.selectorText === originalText
        }, 15000), "the keyboard assignment remains undoable")
        tryCompare(selector, "text", originalText)
        compare(app.documentDirty, originalDirty)
    }

    function test_trackHeaderRevealRoutesToMountedDock() {
        const controller = app.voiceListController()
        const headers = app.trackHeadersPresenter()
        headers.configureViewport(panel.width, panel.height, app.baseFontPx, 1)
        const rows = findChild(panel, "voicegroupRows")
        for (const slot of [0, 2, 4, 8, 12]) {
            rows.positionViewAtIndex(slot, ListView.Contain)
            const row = findChild(panel, "voicegroupRow_" + slot)
            verify(row && row.used === controller.slotIsMarkedUsed(slot),
                   "used marks match the assigned programs and clear on undo")
        }
        verify(headers.rowHeight > 0,
               "the song publishes header geometry: " + headers.rowHeight)
        controller.selectSlot(12)
        const before = controller.revealRequest
        const x = headers.voiceLineRect.x + headers.voiceLineRect.width / 2
        const y = headers.rowHeight / 2
        verify(headers.beginPointer(x, y, Qt.LeftButton, Qt.NoModifier),
               "the mounted song accepts a header press")
        verify(headers.endPointer(x, y, Qt.LeftButton, Qt.NoModifier),
               "the mounted song accepts a header release")
        verify(controller.currentSlot === 0 && controller.revealSlotId === 0
               && controller.revealRequest === before + 1,
               "revealing a track voice selects its program")
        const mounted = findChild(panel, "voicegroupRow_0")
        verify(mounted && mounted.used,
               "revealing a track voice selects its program")
    }

    function test_typeColumnFamiliesAndAlternateChips() {
        const controller = app.voiceListController()
        const header = findChild(panel, "voicegroupTypeHeader")
        const firstIcon = findChild(panel, "voicegroupTypeIcon_0")
        verify(firstIcon.width >= header.implicitWidth
               && firstIcon.width >= app.baseFontPx * 1.5
                   + 2 * app.layoutSpaces.two,
               "the type column fits its header and icon at base-font sizing")
        const types = ["Sample", "Sample", "Sample (fixed pitch)", "Sample (reverse)",
                       "Square 1", "Square 2", "Wave", "Noise", "Keysplit", "Keysplit",
                       "Drumkit", "Drumkit", "Sample"]
        const keys = [0, 0, 0, 2, 4, 6, 8, 10, 12, 12, 14, 14, 0]
        const rows = findChild(panel, "voicegroupRows")
        for (let slot = 0; slot < types.length; ++slot) {
            rows.positionViewAtIndex(slot, ListView.Contain)
            const row = findChild(panel, "voicegroupRow_" + slot)
            const icon = findChild(panel, "voicegroupTypeIcon_" + slot)
            verify(!!row && !!icon, "every populated family renders its glyph")
            compare(row.typeName, types[slot],
                    "the type column publishes family names through tooltip and accessible text")
            compare(icon.Accessible.name, types[slot],
                    "the type column publishes family names through tooltip and accessible text")
            compare(icon.ToolTip.text, types[slot],
                    "the type column publishes family names through tooltip and accessible text")
            compare(row.typeIconKey, keys[slot], "every populated family renders its glyph")
        }
        controller.selectSlot(13)
        rows.positionViewAtIndex(13, ListView.Contain)
        const blank = findChild(panel, "voicegroupRow_13")
        const blankIcon = findChild(panel, "voicegroupTypeIcon_13")
        verify(blank && blankIcon && blank.title.indexOf("[Blank]") >= 0
               && blank.typeName === "" && blank.typeIconKey === -1
               && blankIcon.Accessible.name === "",
               "blank rows publish no type, glyph or accessible name")
        const headers = app.trackHeadersPresenter()
        headers.configureViewport(panel.width, panel.height, app.baseFontPx, 1)
        const headerX = headers.voiceLineRect.x + headers.voiceLineRect.width / 2
        const headerY = headers.rowHeight / 2
        verify(headers.beginPointer(headerX, headerY, Qt.LeftButton, Qt.NoModifier),
               "the header press remains active while the voicegroup changes")
        const selector = findChild(panel, "voicegroupSelector")
        selector.forceActiveFocus()
        selector.text = "fixture_alt"
        keyClick(Qt.Key_Return)
        verify(waitForNative(function() {
            return controller.bankLoadName === "fixture_alt"
                   || app.lastSaveError.length > 0
        }, 15000), "a typed alternate group commits while a header press lands: "
                   + app.lastSaveError + " edit=" + selector.text
                   + " selector=" + controller.selectorText
                   + " load=" + controller.bankLoadName)
        compare(app.lastSaveError, "")
        headers.endPointer(headerX, headerY, Qt.LeftButton, Qt.NoModifier)
        verify(headers.beginPointer(headerX, headerY, Qt.LeftButton, Qt.NoModifier)
               && headers.endPointer(headerX, headerY, Qt.LeftButton, Qt.NoModifier)
               && controller.currentSlot === 0 && controller.revealSlotId === 0,
               "the next header press restores the primary track")
        const alt = ["Square 1 (Alt)", "Square 2 (Alt)", "Wave (Alt)", "Noise (Alt)"]
        for (let i = 0; i < alt.length; ++i) {
            const slot = i + 2
            rows.positionViewAtIndex(slot, ListView.Contain)
            const row = findChild(panel, "voicegroupRow_" + slot)
            const icon = findChild(panel, "voicegroupTypeIcon_" + slot)
            verify(row && icon && row.altChip && row.typeIconKey % 2 === 1
                   && row.typeName === alt[i] && icon.Accessible.name === alt[i],
                   "alternate groups publish alt family names on grey chips")
        }
        controller.selectSlot(13)
        rows.positionViewAtIndex(13, ListView.Contain)
        const altBlank = findChild(panel, "voicegroupRow_13")
        verify(altBlank && !altBlank.used && altBlank.title.indexOf("[Blank]") >= 0,
               "the alternate fixture offers a selectable blank bank slot")
        app.requestUndo()
        verify(waitForNative(function() {
            return controller.bankLoadName === "fixture_rich"
                   && controller.selectorText === "fixture_rich"
        }, 15000), "undo restores the home voicegroup binding")
        controller.selectSlot(12)
        verify(headers.beginPointer(headerX, headerY, Qt.LeftButton, Qt.NoModifier)
               && headers.endPointer(headerX, headerY, Qt.LeftButton, Qt.NoModifier)
               && controller.currentSlot === 0,
               "the next header press restores the primary track")
    }

    function test_blankTemplateAndDockWidth() {
        const controller = app.voiceListController()
        const baseline = panel.Layout.minimumWidth
        controller.selectSlot(13)
        const draft = controller.editorModel()
        const notice = findChild(panel, "voicegroupEditorNotice")
        const type = findChild(panel, "vgTypeCombo")
        const add = findChild(panel, "vgNewSampleButton")
        const edit = findChild(panel, "vgEditSampleButton")
        tryCompare(notice, "visible", false)
        verify(draft.editable && !notice.visible && draft.macro === 0
               && add.width === edit.width && add.height === edit.height,
               "a blank slot shows no notice, matching buttons and the DirectSound default: "
               + "editable=" + draft.editable + " notice=" + notice.visible
               + " macro=" + draft.macro + " sizes=" + add.width + "x" + add.height
               + "," + edit.width + "x" + edit.height)
        draft.changeType(3, "")
        verify(waitForNative(function() {
            return draft.macro === 3 && controller.bankDirty
        }, 15000), "the blank template materializes Square 1 undoably")
        compare(type.currentValue, 3)
        undoVoicegroup()
        verify(waitForNative(function() {
            return draft.macro === 0 && !controller.bankDirty
        }, 15000), "the blank template materializes Square 1 undoably")
        redoVoicegroup()
        verify(waitForNative(function() {
            return draft.macro === 3 && controller.bankDirty
        }, 15000), "the blank template materializes Square 1 undoably")
        undoVoicegroup()
        verify(waitForNative(function() { return !controller.bankDirty }, 15000),
               "blank materialization undo settles the bank")
        for (const slot of [0, 4, 6, 7, 8, 13]) {
            controller.selectSlot(slot)
            compare(panel.Layout.minimumWidth, baseline,
                    "the dock's minimum width ignores the selected voice's family")
        }
    }
    function test_yNewVoicegroupCreatesAndAssignsUndoably() {
        const controller = app.voiceListController()
        statusSpy.target = shellPresenter
        statusSpy.clear()
        const button = findChild(panel, "vgNewVoicegroupButton")
        verify(button !== null, "the mounted dock exposes its New voicegroup button")
        const selector = findChild(panel, "voicegroupSelector")
        const besideName = button.mapToItem(selector, 0, button.height / 2)
        verify(besideName.x >= selector.width && besideName.y >= 0
               && besideName.y <= selector.height
               && button.x + button.width <= panel.width,
               "voicegroup creation remains visible beside the name input")
        mouseClick(button, button.width / 2, button.height / 2)
        verify(waitForNative(function() { return controller.newVoicegroupPrompt }, 5000),
               "the mounted New button opens the name prompt")
        verify(waitForNative(function() {
            const mounted = findChild(panel, "voicegroupNewDialogLoader")
            return mounted !== null && mounted.item !== null
        }, 5000), "the panel mounts the New Voicegroup dialog")
        const dialog = findChild(panel, "voicegroupNewDialogLoader").item
        const nameField = findChild(dialog, "voicegroupNewName")
        verify(waitForNative(function() {
            return nameField !== null && nameField.activeFocus
        }, 5000), "the mounted prompt focuses its visible name entry")
        const accept = dialog.footer.standardButton(Dialog.Ok)
        compare(accept.text, "Create", "the New Voicegroup accept action is titled Create")
        compare(accept.enabled, false, "an empty voicegroup name cannot be accepted")
        for (const key of [Qt.Key_V, Qt.Key_G, Qt.Key_S, Qt.Key_A, Qt.Key_V, Qt.Key_E,
                           Qt.Key_Underscore, Qt.Key_C, Qt.Key_R, Qt.Key_E, Qt.Key_A,
                           Qt.Key_T, Qt.Key_E, Qt.Key_D])
            keyClick(key)
        compare(nameField.text, "vgsave_created", "real text input enters the voicegroup name")
        compare(controller.newVoicegroupCopyLabel, "fixture_rich.inc",
                "the prompt offers the current bank as its copy source")
        compare(accept.enabled, true, "a valid label enables the mounted Create button")
        mouseClick(accept, accept.width / 2, accept.height / 2)
        verify(waitForNative(function() {
            return controller.bankLoadName === "vgsave_created"
                && controller.selectorText === "vgsave_created"
        }, 30000), "Create writes the per-file group and binds _vgsave_created: "
                   + app.lastSaveError)
        compare(app.lastSaveError, "")
        verify(fileProbe.fileFingerprint(
            bootstrap.projectRoot + "/sound/voicegroups/vgsave_created.inc") !== "",
               "the created voicegroup file reaches the disk")
        tryCompare(shellPresenter, "statusText",
                   "Created sound/voicegroups/vgsave_created.inc and assigned it to mus_route101.")
        compare(statusSpy.count, 1, "success publishes one status line")
        verify(shellPresenter.statusText.indexOf("vgsave_created") >= 0
               && shellPresenter.statusText.indexOf("mus_route101") >= 0,
               "the status line names the created file and song: " + shellPresenter.statusText)
        // The choices model updates after the bind; the name field must still show it.
        tryCompare(findChild(panel, "voicegroupSelector"), "text", "vgsave_created")
        app.setEditingVoicegroup(false)
        app.requestUndo()
        verify(waitForNative(function() {
            return controller.bankLoadName === "fixture_rich"
                && controller.selectorText === "fixture_rich"
        }, 15000), "one undo restores the home voicegroup binding")
        verify(fileProbe.fileFingerprint(
            bootstrap.projectRoot + "/sound/voicegroups/vgsave_created.inc") !== "",
               "undo keeps the created file: creation is a project op")
    }

    function test_zzNewVoicegroupCollisionRefuses() {
        const controller = app.voiceListController()
        const created = bootstrap.projectRoot + "/sound/voicegroups/vgsave_created.inc"
        const before = fileProbe.fileFingerprint(created)
        verify(before !== "", "the create leg seeds the colliding voicegroup file")
        app.lastSaveError = ""
        const button = findChild(panel, "vgNewVoicegroupButton")
        verify(button !== null, "the mounted dock exposes its New voicegroup button")
        mouseClick(button, button.width / 2, button.height / 2)
        verify(waitForNative(function() { return controller.newVoicegroupPrompt }, 5000),
               "the mounted New button reopens the name prompt")
        verify(waitForNative(function() {
            const mounted = findChild(panel, "voicegroupNewDialogLoader")
            return mounted !== null && mounted.item !== null
        }, 5000), "the panel mounts the New Voicegroup dialog")
        const dialog = findChild(panel, "voicegroupNewDialogLoader").item
        const nameField = findChild(dialog, "voicegroupNewName")
        verify(waitForNative(function() {
            return nameField !== null && nameField.activeFocus
        }, 5000), "the collision name is entered in the real prompt")
        for (const key of [Qt.Key_V, Qt.Key_G, Qt.Key_S, Qt.Key_A, Qt.Key_V, Qt.Key_E,
                           Qt.Key_Underscore, Qt.Key_C, Qt.Key_R, Qt.Key_E, Qt.Key_A,
                           Qt.Key_T, Qt.Key_E, Qt.Key_D])
            keyClick(key)
        compare(nameField.text, "vgsave_created", "real typing names the existing group")
        compare(dialog.footer.standardButton(Dialog.Ok).enabled, false,
                "a colliding name cannot be accepted")
        controller.acceptNewVoicegroup()
        verify(waitForNative(function() { return app.lastSaveError.length > 0 }, 5000),
               "the colliding create reports its refusal")
        verify(app.lastSaveError.indexOf("vgsave_created") >= 0,
               "the mounted failure names the colliding voicegroup: " + app.lastSaveError)
        compare(fileProbe.fileFingerprint(created), before,
                "the refusal preserves every byte of the created file")
        compare(controller.bankLoadName, "fixture_rich",
                "the refusal leaves the home bank bound")
        keyClick(Qt.Key_Escape)
        verify(waitForNative(function() { return !controller.newVoicegroupPrompt }, 5000),
               "Escape dismisses the refused prompt")
    }

    function test_zMountedSongReloadPresentsResolvedBank() {
        const shell = createFullShell()
        const session = shell.shellPresenter.session
        session.openProjectAndSong(bootstrap.projectRoot, "mus_route101")
        verify(waitForNative(function() {
            return session.songOpen || session.lastSaveError.length > 0
        }, 30000), "the copied song opens in the production shell")
        compare(session.lastSaveError, "")
        const dock = findChild(shell, "voicegroupPanel")
        const voice = session.voiceListController()
        verify(dock !== null, "the voicegroup dock is mounted in the shell")
        tryCompare(voice, "isBound", true, 5000)
        compare(voice.bankLoadName, "fixture_rich",
                "A055: opening the copied song presents the fixture rich bank in the dock")
        const rows = findChild(dock, "voicegroupRows")
        verify(rows !== null, "the mounted dock contains voice rows")
        rows.positionViewAtIndex(0, ListView.Contain)
        tryVerify(function() {
            const first = findChild(dock, "voicegroupRow_0")
            return first !== null && first.used
                   && first.title.indexOf("fixture_loop") >= 0
        }, 5000, "A059: the opened bank presents the fixture loop voice in slot zero")

        const selector = findChild(dock, "voicegroupSelector")
        verify(selector !== null, "the mounted dock exposes its voicegroup selector")
        selector.forceActiveFocus()
        selector.text = "fixture_alt"
        keyClick(Qt.Key_Return)
        verify(waitForNative(function() {
            return voice.bankLoadName === "fixture_alt" || session.lastSaveError.length > 0
        }, 15000), "the dock commits the alternate voicegroup argument")
        compare(session.lastSaveError, "")
        session.requestSave()
        verify(waitForNative(function() {
            return !session.documentDirty && !session.saveInProgress
                   || session.lastSaveError.length > 0
        }, 30000), "the new song voicegroup argument persists before reload")
        compare(session.lastSaveError, "")
        const originalPage = session.songTabs.selectedPage
        const originalId = session.songTabs.selectedId
        const songs = session.songDockController().songListPresenter()
        const list = findChild(shell, "songList")
        verify(list !== null, "the production Songs list is mounted for reload")
        let songIndex = -1
        for (let i = 0; i < songs.rowCount; ++i) {
            if (songs.songId(i) === songs.currentSongId)
                songIndex = i
        }
        verify(songIndex >= 0, "the opened song remains in the mounted Songs list")
        list.positionViewAtIndex(songIndex, ListView.Contain)
        tryVerify(function() {
            const row = list.itemAtIndex(songIndex)
            return row !== null && row.song.text.indexOf("mus_route101") >= 0
        }, 3000, "the mounted Songs dock exposes the saved song for reload")
        const songRow = list.itemAtIndex(songIndex)
        mouseDoubleClickSequence(songRow, songRow.width / 2, songRow.height / 2,
                                 Qt.LeftButton)
        verify(waitForNative(function() {
            return session.songTabs.selectedId === originalId
                   && session.songTabs.selectedPage !== originalPage
                   && session.songTabs.selectedPage !== null
                   && session.songTabs.selectedPage.isReady
                   || session.lastSaveError.length > 0
        }, 30000), "the saved song reloads in its original tab")
        compare(session.lastSaveError, "")
        compare(voice.bankLoadName, "fixture_alt",
                "A056: reloading the song presents its newly resolved fixture alt bank")
        rows.positionViewAtIndex(0, ListView.Contain)
        tryVerify(function() {
            const reloaded = findChild(dock, "voicegroupRow_0")
            return reloaded !== null && reloaded.used
                   && reloaded.title.indexOf("fixture_bass") >= 0
        }, 5000, "the reloaded dock presents fixture bass instead of the old loop voice")
    }

    function test_zzzzzImportVoicegroupCopiesWithoutAssigning() {
        const controller = app.voiceListController()
        const originalBank = controller.bankLoadName
        const originalAssignment = controller.selectorText
        mouseClick(findChild(panel, "vgNewVoicegroupButton"))
        const loader = findChild(panel, "voicegroupNewDialogLoader")
        tryVerify(function() { return loader.item && loader.item.opened })
        const importButton = findChild(loader.item, "voicegroupImportButton")
        const picker = findChild(loader.item, "voicegroupImportPicker")
        verify(!!importButton, "Object exists")
        verify(!!picker, "Object exists")
        const root = bootstrap.projectRoot
        const source = root + "/data/external_voicegroup.s"
        const target = root + "/sound/voicegroups/fixture_imported.inc"
        picker.currentFolder = "file://" + root + "/data"
        mouseClick(importButton)
        tryCompare(picker, "visible", true)
        const files = findChild(panel.Window.window, "fileDialogListView")
        verify(!!files, "Object exists")
        let row = null
        tryVerify(function() {
            for (let i = 0; i < files.count; ++i) {
                const item = files.itemAtIndex(i)
                if (item && item.fileName === "external_voicegroup.s") {
                    row = item
                    return true
                }
            }
            return false
        })
        mouseDoubleClickSequence(row, row.width / 2, row.height / 2, Qt.LeftButton)
        verify(waitForNative(function() {
            return shellPresenter.statusText === "Imported sound/voicegroups/fixture_imported.inc."
        }, 5000), shellPresenter.statusText)
        tryCompare(loader, "item", null)
        compare(fileProbe.fileFingerprint(target), fileProbe.fileFingerprint(source))
        compare(controller.bankLoadName, originalBank)
        compare(controller.selectorText, originalAssignment)

        mouseClick(findChild(panel, "voicegroupDropdownButton"))
        const choices = findChild(panel, "voicegroupChoicesList")
        controller.filterVoicegroupChoices("fixture_imported")
        tryVerify(function() {
            const option = choices.itemAtIndex(0)
            return option && option.text === "fixture_imported"
        })
        mouseClick(choices.itemAtIndex(0))
        verify(waitForNative(function() { return controller.bankLoadName === "fixture_imported" }, 10000),
               "the import is available for an explicit song assignment")
        app.setEditingVoicegroup(false)
        app.requestUndo()
        verify(waitForNative(function() { return controller.bankLoadName === originalBank }, 10000),
               "undo restores the assignment without undoing the import")
        compare(fileProbe.fileFingerprint(target), fileProbe.fileFingerprint(source))

        const saveError = app.lastSaveError
        mouseClick(findChild(panel, "vgNewVoicegroupButton"))
        tryVerify(function() { return loader.item && loader.item.opened })
        controller.importVoicegroupFile("file://" + source)
        verify(waitForNative(function() {
            return shellPresenter.statusText.startsWith("Voicegroup import failed:")
                && shellPresenter.statusText.includes("already exists")
        }, 5000), shellPresenter.statusText)
        compare(app.lastSaveError, saveError)
        compare(fileProbe.fileFingerprint(target), fileProbe.fileFingerprint(source))
    }

    function test_fileNewVoicegroupOpensSharedDialog() {
        const shell = createFullShell()
        const session = shell.shellPresenter.session
        const file = findChild(shell, "shellFileMenu")
        const action = findChild(file, "shellAction_file.new_voicegroup")
        const dock = findChild(shell, "voicegroupPanel")
        verify(!!file && !!action && !!dock, "Object exists")
        const header = findChild(dock, "vgNewVoicegroupButton")
        const loader = findChild(dock, "voicegroupNewDialogLoader")
        verify(!!header && !!loader, "Object exists")
        compare(action.text, "New Voicegroup...")
        compare(action.enabled, false)

        session.openProject(bootstrap.projectRoot)
        verify(waitForNative(function() { return session.projectOpen }, 30000))
        compare(action.enabled, false)
        session.openSong("mus_route101")
        verify(waitForNative(function() { return session.songOpen && header.enabled }, 30000))
        file.open()
        tryCompare(file, "opened", true)
        tryCompare(action, "enabled", true)
        mouseClick(action)
        tryVerify(function() { return loader.item && loader.item.opened })
        verify(!!findChild(loader.item, "voicegroupImportButton"), "Object exists")
        mouseClick(loader.item.footer.standardButton(Dialog.Cancel))
        tryCompare(loader, "item", null)

        mouseClick(header)
        tryVerify(function() { return loader.item && loader.item.opened })
        mouseClick(loader.item.footer.standardButton(Dialog.Cancel))
        tryCompare(loader, "item", null)
    }

}

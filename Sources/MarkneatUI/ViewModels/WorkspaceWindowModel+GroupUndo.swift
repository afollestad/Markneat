import MarkneatAppCore
import MarkneatKit

/// Why a step that runs several (`FileUndoStep.together`) couldn't be done.
struct GroupUndoFailure: Error {
    /// What the one that failed threw.
    let cause: any Error
    /// The step to try again, those done before the failure having gone back; `nil` when one of them couldn't.
    let retry: FileUndoStep?
    /// What its steps said, to show after `cause`.
    let errors: GatheredErrors
}

extension FileUndoStep {
    /// `steps`, done together in this order as one drop did them, as one step: undone the other way round, each giving
    /// back its own step, which go together in the order they ran, so the step back undoes them the other way round in
    /// its turn, and two items one shares an image or a name with the other always go as they first went. `nil` for
    /// none; one stays itself. Cancel partway (a redone copy's) keeps what went as the step back, as Cancel does a drop;
    /// one that fails partway takes back what went (`GroupUndoFailure`).
    static func together(_ name: String, _ steps: [FileUndoStep]) -> FileUndoStep? {
        guard steps.count > 1 else {
            return steps.first
        }
        return FileUndoStep(name, notes: steps.flatMap(\.notes)) { model in
            let errors = GatheredErrors()
            let shown = model.shownState
            var back: [FileUndoStep] = []
            for (index, step) in steps.enumerated().reversed() {
                guard let run = step.run else {
                    continue
                }
                let said = GatheredErrors()
                do {
                    back.append(try await model.gathering(into: said) { try await run(model) })
                    errors.add(said)
                } catch let error as CancellationError {
                    guard !back.isEmpty else {
                        throw error
                    }
                    break
                } catch {
                    let again = await model.takeBack(back, saying: said)
                    guard again.count == back.count else {
                        errors.add(said)
                        throw GroupUndoFailure(cause: error, retry: nil, errors: errors)
                    }
                    await model.showAgain(shown)
                    // What was said of those taken back no longer holds.
                    throw GroupUndoFailure(cause: error, retry: together(name, steps[...index] + again), errors: said)
                }
            }
            errors.show(name)
            return together(name, back) ?? FileUndoStep(name)
        }
    }
}

extension WorkspaceWindowModel {
    /// What a window forgets of an item that leaves its workspace, which one that comes straight back needs.
    fileprivate struct ShownState {
        let openFile: String?
        let marks: ItemMarks
    }

    fileprivate var shownState: ShownState {
        let state = services.workspaceState.state(for: workspace)
        var marks = ItemMarks.nothing
        marks.autoNamed = state.autoNamedFiles
        marks.remoteImages = state.remoteImageFiles
        marks.expanded = state.expandedFolders
        marks.pinned = state.pinnedFiles
        return ShownState(openFile: openFile, marks: marks)
    }

    fileprivate func showAgain(_ shown: ShownState) async {
        services.workspaceState.restore(shown.marks, in: workspace)
        expandedFolders.formUnion(shown.marks.expanded)
        // As in `cameBack`: back so soon, the file index may never have heard they went.
        tagIndex?.itemsCameBack(fileIndex?.files ?? [])
        await loadTree()
        await reopen(shown.openFile)
    }

    /// Runs `back`, the other way of steps just done, last first; gives back those that ran, in the order they first
    /// went. One that fails doesn't stop the rest, so as much as can goes back.
    fileprivate func takeBack(_ back: [FileUndoStep], saying said: GatheredErrors) async -> [FileUndoStep] {
        var again: [FileUndoStep] = []
        for step in back.reversed() {
            guard let run = step.run else {
                continue
            }
            await gathering(into: said) {
                do {
                    again.append(try await run(self))
                } catch is FileUndoReported {
                } catch is CancellationError {
                } catch {
                    report(WorkspaceError("Couldn't Put an Item Back", error))
                }
            }
        }
        return again
    }

    /// Shows why `step`, an undo or else a redo, couldn't be done, and puts it back on the undo manager where it was, by
    /// way of `back`, for once it can be: a group that changed nothing, or one that reads a locked note. One whose copy has
    /// no Trash to go to asks to delete it instead. Any other takes the window's file steps with it.
    func stepFailed(_ step: FileUndoStep, _ error: any Error, back: FileUndoStep, undoing: Bool) {
        let group = error as? GroupUndoFailure
        let cause = group?.cause ?? error
        let isLocked = if case FileUndoError.locked = cause { true } else { false }
        let hasNoTrash = undoing && FileOperations.hasNoTrash(cause)
        let retry = if let group { group.retry } else { isLocked || hasNoTrash ? step : nil }
        if let retry, putBack(retry, over: back, undoing: undoing) {
            if hasNoTrash, confirmation == nil {
                confirmation = .undoForGood(retry.name, registered: retry.registeredAt)
                return
            }
        } else {
            dropAllFileUndo(through: back.registeredAt)
        }
        let title = "Couldn't \(undoing ? "Undo" : "Redo") \(step.name)"
        let done = undoing ? "undone" : "redone"
        var reasons = cause is FileUndoReported ? [] : [WorkspaceError(title, cause).message]
        if let group, group.retry == nil {
            reasons.append("Some items had already been \(done) and couldn't be put back as they were. "
                + "Check where each one is, and \(PlatformWords.trash).")
        } else if group != nil, reasons.isEmpty, confirmation == nil {
            // What its item said reads as if the rest had gone, unless it asked about unsaved edits.
            reasons.append("One item couldn't be \(done), so none were.")
        }
        if !reasons.isEmpty {
            show(WorkspaceError(title, message: reasons.joined(separator: " ")))
        }
        group?.errors.show(step.name)
    }
}

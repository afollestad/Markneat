## iCloud Sync

- **Tell the person to deploy the schema (`RELEASING.md`) before anyone opens a canary or release whose commit adds a record type or field:** both sync with Production.
- **Keep every change sync still owes in `SyncBaseStore`, and queue it again as sync connects (`WorkspaceSync.resume`)**: the transport drops its queue at each connection (`CloudKit/CloudKitSyncTransport.swift`'s `replaceEngine`).
- **Hold a syncing workspace's never-synced items and its zone's save (`rejoining`) until a whole fetch applies its zone, whenever this Mac forgot the zone (`WorkspaceSync.forgetToMerge`) or fetches skip it (`takesChanges`)**; sent first, they duplicate the zone's own on other Macs.
- **Leave files another sync claims (`SyncClaimSource`, `WorkspaceSync+Claims.swift`) out of every listing, compare, and write in `WorkspaceSync`:** one it sent would reach the account's other Macs as a private file, outside its share.
- **Never infer a deletion from something missing:** a folder that can't be listed sends nothing, a zone that vanished without a tombstone is kept here detached, and a workspace another Mac deleted waits for the person to confirm.
- **Never delete a workspace's own record (`SyncRecordID.workspace`) apart from its zone**: a zone delivered whole without it, listing it deleted, or with it saved anew reads as made again (`WorkspaceSync.isMadeAgain`).
- **Apply another Mac's changes to a workspace, and compare it, only under `InternalWorkspaceRegistry.intactDirectory(for:)`**, never `directory(for:)`: a folder replaced outside Markneat would list empty, and its files would go on every Mac.
- **Write workspace files only through `Sources/MarkneatKit/Storage/CoordinatedFiles.swift` and `FileTrashing`, and never overwrite a file whose session has unsaved edits** (`WorkspaceSyncHost.hasUnsavedEdits`).
- **Apply another Mac's workspace changes only through `Sources/MarkneatKit/Workspace/InternalWorkspaceRegistry+Sync.swift`, and its settings through `SettingsStore.apply(remote:)`**, never `create`, `rename`, `delete`, or `update`, which report a local change that would go back out.
- **Keep the container ID `iCloud.com.afollestad.markneat` the same in `SyncAvailability.swift`, `scripts/lib/provisioning_profile.py`, and `Config/Entitlements/`**; a mismatch quietly leaves sync unavailable (`scripts/lib/provisioning_profile_tests.py` checks).
- **Await `CKSyncEngine`'s methods only from a detached task** (`CloudKitSyncTransport.detached`, `CloudKit/CloudKitEngineDelegate.swift`): a task begun inside an engine callback, as sync's often are, keeps its task-local values, and the engine traps on the await.
- **Distrust records in this account's own workspace zones too, by who saved them (`SyncRecord.modifiedBy`):** anyone who can edit a shared note can save records there of any type, name, and payload.
- **Keep pins in their own library records (`WorkspaceSync+Pins.swift`), never in a note's file record:** a share would carry them to its people.
- **Seal or drop what sync keeps of a note in the clear wherever a note is locked (`WorkspaceSync.notesLocked`)**; a new copy sync keeps on disk belongs there too.
- **Never log a record, payload, name, path, or file content;** log through `SyncLog` in fixed text with counts, kinds, and CloudKit error codes.

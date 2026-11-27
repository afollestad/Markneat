## iCloud Sync

These instructions cover `Sources/MarkneatKit/Sync/`: the records, what sync keeps on this Mac, the coordinator (`WorkspaceSync`) behind its transport, and the CloudKit transport in `CloudKit/`.

- **Put every record field in `encryptedValues`, under a fixed name** (`CloudKit/CloudKitRecords.swift`), except a large file's asset, which CloudKit encrypts itself. Field names, record types, and zone names are plaintext schema that Production can never lose, so never derive one from a variable or ID.
- **Bump `SyncPayloads.schemaVersion` whenever a payload gains or renames a key, or a synced setting gains a value** (a new `AppTheme` case), so an older Mac holds it back instead of writing it back without the field or with its default.
- **Never infer a deletion from something missing.** A folder that can't be listed sends nothing (`WorkspaceScanner.scan` returns `nil`); a zone that vanished without a tombstone is kept here, detached; a workspace another Mac deleted waits for the person to confirm.
- **Write workspace files only through `Sources/MarkneatKit/Storage/CoordinatedFiles.swift` and `FileTrashing`**, so an open `DocumentSession` reloads or follows; never overwrite a file whose session has unsaved edits (`WorkspaceSyncHost.hasUnsavedEdits`).
- **Apply another Mac's workspace changes only through `Sources/MarkneatKit/Workspace/InternalWorkspaceRegistry+Sync.swift`, and its settings through `SettingsStore.apply(remote:)`**, never `create`, `rename`, `delete`, or `update`, which report a local change that would go back out.
- **Keep the container ID `iCloud.com.afollestad.markneat` the same in `SyncAvailability.swift`, `scripts/lib/provisioning_profile.py`, and `Config/Entitlements/`**; a mismatch quietly leaves sync unavailable (`scripts/lib/provisioning_profile_tests.py` checks).
- **Await `CKSyncEngine`'s methods only from a detached task** (`CloudKitSyncTransport.detached`, `CloudKit/CloudKitEngineDelegate.swift`): a task begun inside an engine callback, as sync's often are, keeps its task-local values, and the engine traps on the await.
- **Never log a record, payload, name, path, or file content.** Log through `SyncLog` in fixed text with counts, kinds, and CloudKit error codes, and describe transport errors the same way (`CloudKitRecords.describe`).

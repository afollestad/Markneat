## Settings Window

These instructions cover the Settings window's views under `Sources/Markneat/Views/Settings/`.

- **Build rows from the shared settings types.** Use `SettingsFormSection` and `SettingsFormRow` for cards and rows, `SettingsResponsiveControlRow` for label/control pairs, `SettingsToggleRow` for switches, `SettingsMenuPicker` for choices, and `SettingsErrorLabel` for a row's failure; `SettingsControlHorizontalSizing` documents which controls fill and which hug.
- **Keep settings navigation reachable.** `SettingsScreen` switches from the side list to the scrolling chip strip before the side list can be clipped.
- **Keep pages sorted alphabetically by title.** `SettingsPage.allCases` (`Sources/Markneat/ViewModels/SettingsModel.swift`) drives the side list and the chip strip, so update the enum, `SettingsDetail`'s switch, and the Settings snapshots together.
- **Write settings only through `SettingsStore.update`, by way of `SettingsModel.update` or `ICloudSyncModel`'s toggles.** It stamps each changed field for iCloud sync; a value written any other way never syncs and can be lost to another Mac's edit.

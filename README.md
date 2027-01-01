<p align="center">
  <picture>
    <source srcset="docs/images/app-icon-dark.png" media="(prefers-color-scheme: dark)">
    <img src="docs/images/app-icon-light.png" alt="" width="96" height="96">
  </picture>
</p>

<h1 align="center">Markneat</h1>

<p align="center">A fast, native Markdown editor for the Mac, iPhone, and iPad that shows your writing the way it reads.</p>

<p align="center">
  <a href="https://github.com/afollestad/Markneat/releases/latest/download/Markneat.app.zip">
    <img src=".github/download-macos.svg" alt="Download Markneat for macOS (latest release)" width="280" height="48">
  </a>
</p>

<p align="center">
  <picture>
    <source srcset="docs/images/devices-dark.webp" media="(prefers-color-scheme: dark)">
    <img src="docs/images/devices-light.webp" alt="Markneat on a Mac, an Apple Watch, an iPad, and an iPhone, each showing the same travel note, the Mac, iPad, and iPhone with its illustration of maple trees, and the Mac and iPad showing the workspace's notes in a sidebar." width="880" height="590">
  </picture>
</p>

The iPhone and iPad app, with its Apple Watch app, is coming to the App Store. More screenshots are at [markneat.af.codes](https://markneat.af.codes).

## Features

- **Write in a rendered view.** Headings, lists, tables, images, footnotes, and highlighted code look finished as you type, and Markdown you type, like `# ` or `**bold**`, turns into formatting. The Markdown source is one switch away, with the toolbar's `</>` button (or ⌘/ with a keyboard).
- **Edit without the Markdown.** The toolbar, the Format and Insert menus, and a slash menu (`/`) style text and add blocks. Tables, images, and lists are edited in place (Tab, or a swipe on a trackpad, iPhone, or iPad, nests a list item), tags and properties show as pills and fields, and any block drags anywhere. Draw a sketch with a finger, Apple Pencil, or a Mac's pointer, and reopen it to edit. If iOS closes Markneat while you're drawing one, its note offers it back when you open it.
- **Keep your files as they are.** Markneat edits plain Markdown files in place and saves every part you didn't touch exactly as it was. Images you add are copied into an `assets` folder beside the file, unless they're already in its folder or one inside it.
- **Work in folders or iCloud.** Open any folder of Markdown files as a workspace, from your Mac or the Files app, or keep notes in iCloud workspaces that sync, encrypted, to your other devices. On iPhone and iPad, open a single Markdown file from the Files app too; open its folder instead to see and add images. If two devices edit a note in an iCloud Drive folder at once, opening the note keeps both versions, one in a copy beside it. What's in the notes you lock is end-to-end encrypted, and with Advanced Data Protection on for iCloud, so is everything that isn't shared. Move or rename a note in Markneat, and its images keep showing and links to it from the same workspace follow it. Delete one, and the images only it shows go with it, and come back when you undo that. On iPhone, iPad, and Apple Watch, deleted notes wait in Recently Deleted for 30 days, and come back with their images.
- **Share notes.** Share a note in an iCloud workspace, with its images, through iCloud: with the people you invite or anyone with the link, to view or to edit. Opening a link puts the note in the iCloud workspace you pick, where everyone's edits reach it, and renaming it renames it for everyone. Leaving a shared note, or its owner no longer sharing it with you, moves it to the trash. Under a shared note, the status bar says whom it's shared with or by and who edited it last; tap or click it for everyone's access and the latest edits. Share also sends a copy of the file, or exports it.
    - Images, video, audio, and PDFs you add to a note you share go to everyone on it, as long as they're in its folder or one inside it, where Markneat puts those you drop or paste in. Someone else adding a link to a file of yours doesn't share that file. Files the note shows that are hidden, outside the workspace, larger than 50 MB, linked by a full path, or that someone else may have linked stay out when you first share it, and Markneat tells you which; add a copy of a smaller one to the note to share it.
    - The people you share a note with get the names of the folders it's in, though Markneat doesn't show them. Its name goes unencrypted to Apple, as the share's title. Unless you lock it, a shared note is end-to-end encrypted only if everyone on it has Advanced Data Protection on, and never if anyone with the link can open it. The names of the people on a share, and on a note you own, the email address or phone number each person was invited at, are kept on your devices to show in the status bar. Your edits to a shared note carry your name: the one iCloud gives you, or on a Mac where it gives none, as it often doesn't to a note's owner, your Mac account's full name. The others on the note see it where iCloud gives them no name for you, as for a Managed Apple Account, and in the names of conflict copies.
- **Lock notes with a password.** Lock a note from the File menu or its menu in the sidebar, and its text, with the images only locked notes show, is encrypted wherever the file goes: on your devices, in iCloud, and in any folder you keep it in. One password, set as you lock the first note or in Settings ▸ Notes Password, opens all your locked notes on all your devices, and Markneat warns you if the one you choose looks easy to guess. Once you've typed it on a device, Touch ID, Face ID, or the device's passcode (on a Mac, your login password) can open them there instead: opening a locked note then asks for Touch ID or Face ID at once. Turn it off in Settings ▸ Notes Password, or where you first type the password on a device, and your notes take the password each time. They lock again once you haven't used Markneat for five minutes, or as long as you choose (on a Mac, you can have them lock as soon as you switch to another app), when a Mac sleeps or its screen locks, and as soon as you leave Markneat on an iPhone, iPad, or Apple Watch, or lower your wrist. Writing Tools are off in a locked note, since they can send its text to Apple's servers.
    - **Nobody can recover the password.** If you forget it, your locked notes stay locked, unless a device still opens them with Touch ID, Face ID, or its own passcode or login password: there, Settings ▸ Notes Password ▸ Forgot password sets a new one that opens them too.
    - A locked note's name isn't encrypted, nor are images that a note that isn't locked also shows or that are outside the workspace, or PDFs, video, and audio. Copies made before you locked it, as in a backup, stay readable, and if another device had edits to the note that hadn't synced when you locked it, they're kept beside it in a conflict copy that isn't locked.
    - Even while your notes are unlocked, search finds a locked note only by its name, the tag filter leaves it out, and the sidebar shows nothing of its text. Unlock them before you move, rename, or delete other notes: a locked note's links don't follow while it can't be opened, and a deleted note's images stay behind, as a locked note may show them.
    - You can share a locked note, but the people you share it with need your notes password, which opens all your locked notes. Edit locked notes only in an up-to-date Markneat, on all your devices and those of anyone you share them with: other apps and earlier versions show the encrypted text, and changing it there can make the note impossible to open.
- **Find anything.** Quick Open, search across a workspace, a filter for notes by their tags, Find and Replace, an outline of the headings, and under each note's name in the sidebar, a line Apple Intelligence writes about it on your device (or its first sentence), how many of its tasks are done, and its tags, which you can change from the note's menu in the sidebar without opening it. Pin the notes you come back to, and they sit above the others in the sidebar, pinned on your other devices too in an iCloud workspace.
- **Print and export.** Print, or export a PDF or a web page that looks as the file does.
- **Make it yours.** Light and dark themes, fonts, line spacing, column width, and text size, with spelling checked as you type.
- **Accessible and fast.** Writing Tools work across paragraphs and VoiceOver across the whole document, and large files open quickly and scroll smoothly.
- **Widgets.** Your recent or pinned notes in a workspace you choose, and a button for a new note, on the desktop and the Home Screen; your latest note and a New Note button on the Lock Screen; and a New Note control for Control Center. A locked iPhone or iPad hides the notes' summaries.
- **Preview without opening.** Quick Look shows Markdown files formatted when you press Space in Finder, or tap one in the Files app on iPhone and iPad. A preview runs nothing in the file and loads nothing from the web; to show images in a folder such as Documents, macOS may first ask to let Markneat read it.
- **On Apple Watch,** Markneat keeps its own copy of your iCloud workspaces: read a note, tick off its tasks, add a line or edit one, start a note, lock one or unlock it, and search or filter by tag. Complications put your recent or pinned notes and a New Note button on a watch face.
- **On the Mac,** Finder shows a file's first page as its icon, from the next time you log in after installing Markneat; grammar can be checked as you type; and Markneat installs its own updates when you choose.

On first launch, Markneat adds a Welcome note to its Notes workspace, with shortcuts and tips.

## Requirements

A Mac with Apple silicon running macOS 26 or later, or an iPhone or iPad running iOS 26 or iPadOS 26 or later. The watch app needs an Apple Watch running watchOS 26 or later, paired with an iPhone.

## Build from source

Building needs Homebrew and Xcode 26 or later, prepared as [DEVELOPMENT.md](DEVELOPMENT.md#requirements) describes. Then set up once, and build and run:

```sh
./scripts/setup.sh
./scripts/desktop/build.sh
./scripts/desktop/run.sh
```

`./scripts/desktop/run.sh -b` builds and runs in one step. The iPhone and iPad app and the Apple Watch app need Xcode 27: `./scripts/ios/run.sh` and `./scripts/watch/run.sh` build one and run it on a simulator. Each build is "Markneat Dev", which keeps its settings and iCloud workspaces apart from a released Markneat. See [DEVELOPMENT.md](DEVELOPMENT.md) for tests and everything else about working on Markneat.

## License

Markneat is licensed under the GNU General Public License v3.0. See [LICENSE.md](LICENSE.md).

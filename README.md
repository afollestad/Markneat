<p align="center">
  <picture>
    <source srcset="docs/images/app-icon-dark.png" media="(prefers-color-scheme: dark)">
    <img src="docs/images/app-icon-light.png" alt="" width="96" height="96">
  </picture>
</p>

<h1 align="center">Markneat</h1>

<p align="center">A fast, native Markdown editor for macOS that shows your writing the way it reads.</p>

<p align="center">
  <a href="https://github.com/afollestad/Markneat/releases/latest/download/Markneat.app.zip">
    <img src=".github/download-macos.svg" alt="Download Markneat for macOS (latest release)" width="280" height="48">
  </a>
</p>

## Features

Screenshots are at [markneat.af.codes](https://markneat.af.codes).

- **Write in a rendered view.** Headings, lists, tables, images, footnotes, and highlighted code look finished as you type, and Markdown you type, like `# ` or `**bold**`, turns into formatting. ⌘/ switches to the Markdown source and back. The toolbar, the Format and Insert menus, and their shortcuts work in the source too, apart from Format ▸ Table and Exit Code Block.
- **Edit without the Markdown.** The toolbar, the Format and Insert menus, and a slash menu (`/`) style text and add blocks. Tables, images, and lists are edited in place, front matter shows as fields and tags, and any block drags anywhere.
- **Keep your files as they are.** Markneat edits plain Markdown files in place and saves every part you didn't touch exactly as it was. Images you add are copied into an `assets` folder beside the file, unless they're already in its folder or one inside it.
- **Work in folders or iCloud.** Open any folder of Markdown files as a workspace, or keep notes in iCloud workspaces that sync, end-to-end encrypted, to your other Macs. Move or rename a note in Markneat, and its images keep showing and links to it from the same workspace follow it.
- **Share notes.** Share in the toolbar shares a note in an iCloud workspace, with its images, through iCloud: with the people you invite or anyone with the link, to view or to edit. Opening a link puts the note in the iCloud workspace you pick, where everyone's edits reach it, and renaming it renames it for everyone. Leave Shared Note…, or the owner no longer sharing it with you, moves it to the Trash. Under a shared note, the status bar says whom it's shared with or by and who edited it last; click it for everyone's access and the latest edits. Share also sends a copy of the file, or exports it.
    - The people you share a note with get the names of the folders it's in, though Markneat doesn't show them. Its name goes unencrypted to Apple, as the share's title, and a note anyone with the link can open isn't end-to-end encrypted. The names of the people on a share, and on a note you own, the email address or phone number each person was invited at, are kept on your Macs to show in the status bar. Your edits to a shared note, renames included, carry your name: the one iCloud gives you on that Mac, or where it gives none, as it often doesn't to a note's owner, your Mac account's full name. The others on the note see it where iCloud gives them no name for you, as for a Managed Apple Account, and in the names of conflict copies.
- **Find anything.** Quick Open (⇧⌘O), search across a workspace (⇧⌘F), a filter for notes by their tags, Find (⌘F) and Replace (⌥⌘F), an outline of the headings (⌥⌘I), and under each note's name in the sidebar, a line Apple Intelligence writes about it on your Mac (or its first sentence), how many of its tasks are done, and its tags; rest the pointer on a note to see them in full.
- **Print and export.** Print, or export a PDF or a web page that looks as the file does.
- **Preview in Finder.** Press Space on a Markdown file, and Quick Look shows it formatted, with the images beside it. A preview runs nothing in the file and loads nothing from the web; to show images in a folder such as Documents, macOS may first ask to let Markneat read it. Finder also shows a Markdown file's first page as its icon, from the next time you log in after installing Markneat.
- **Make it yours.** Light and dark themes, fonts, line spacing, column width, and text size. Spelling is checked as you type, and grammar too if you like.
- **At home on the Mac.** Writing Tools work across paragraphs and VoiceOver across the whole document, large files open quickly and scroll smoothly, and Markneat installs its own updates when you choose.

On first launch, Markneat adds a Welcome note to its Notes workspace, with more shortcuts and tips.

## Requirements

A Mac with Apple silicon, running macOS 26 or later.

## Build from source

Building needs Homebrew and Xcode 26 or later, prepared as [DEVELOPMENT.md](DEVELOPMENT.md#requirements) describes. Then set up once, and build and run:

```sh
./scripts/setup.sh
./scripts/desktop/build.sh
./scripts/desktop/run.sh
```

`./scripts/desktop/run.sh -b` builds and runs in one step. The build is "Markneat Dev", which keeps its settings and iCloud workspaces apart from a released Markneat. See [DEVELOPMENT.md](DEVELOPMENT.md) for tests and everything else about working on Markneat.

## License

Markneat is licensed under the GNU General Public License v3.0. See [LICENSE.md](LICENSE.md).

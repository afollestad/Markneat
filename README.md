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

- **Write in a rendered view.** Headings, lists, quotes, links, images, tables, and code look finished while you type, and typing Markdown (`# `, `> `, `**bold**`, `[link](url)`) turns into formatting as you go.
- **Format without the Markdown.** The toolbar, the Format and Insert menus, and a slash menu (`/`) style text and add blocks, and ⌘K edits links, which ⌘-click opens.
- **Add pictures.** Paste or drag in an image, or choose Insert ▸ Image…: one already in the file's folder is linked where it is, and anything else is copied into an `assets` folder beside the file. Drag an image's corner to resize it. Images from the web load only once you allow them for that file.
- **Edit tables in place.** Type in the cells of a table as it shows: Tab moves between cells, Return goes down a row, and Insert ▸ Table (or `| a | b |` and Return) starts one. Cells hold styled text, links, and images too. Format ▸ Table adds and removes rows and columns and aligns them, and a table wider than the page scrolls sideways.
- **Write code and HTML too.** Code blocks are highlighted for the common languages and scroll sideways, and HTML blocks show what they render to until you click into them.
- **Shape lists and move blocks.** Tab and ⇧Tab nest list items, a click checks off a task, and every block has a handle to drag it anywhere, into lists and quotes too.
- **Rewrite and listen across the whole document.** Writing Tools proofread and rewrite a selection that runs across paragraphs, leaving code and tables alone, and undo in one step; VoiceOver reads the document as one text, with a Headings rotor and actions to check tasks and edit tables.
- **Select, copy, and find across the whole document.** Selections run across paragraphs, lists, and tables; copies paste as Markdown into plain text and as formatted text everywhere else; and Find and Replace cover every block.
- **Get around quickly.** Quick Open (⇧⌘O) opens a file from a few letters of its name, the sidebar searches every file in the workspace (⇧⌘F), and the outline (⌥⌘I) jumps to any heading. The bar under the file counts its words, and those you've selected.
- **Print and share.** Print, or export a PDF, with each page titled and numbered and no block split across pages; or export a web page that looks as the file does here, light or dark, with its images in a folder beside it.
- **Make it look your way.** Settings pick a light or dark theme, the fonts for text, headings, and code, the line spacing, and how wide the column runs, and ⌘+ and ⌘− change the text size.
- **Keep your files as they are.** Markneat edits plain `.md` files in place and leaves every part you didn't touch exactly as it was.
- **Work in folders.** Open any folder and browse its Markdown files in a sidebar, or keep notes in iCloud workspaces that follow you across your Macs.
- **Sync through iCloud.** Your iCloud workspaces, and your settings, sync end-to-end encrypted to every Mac signed in to your iCloud account. Notes edited on two Macs at once merge, or keep both versions when they can't; a workspace deleted on one Mac goes to the Trash on another only once you confirm, and one you keep can sync again from Settings ▸ iCloud.
- **Reorganize without breaking links.** Drag files and folders in the sidebar to move them (hold Option to copy), or send them to another workspace with Move To and Copy To. A moved note takes the images beside it along, moving the ones no other note uses, and its links and images still point where they did; links to it from your other notes follow it, through renames too, footnotes and Obsidian `[[wiki links]]` included. With the sidebar active, ⌘Z takes back a rename, move, copy, or move to the Trash. Drag files and folders between windows, or in from and out to Finder, too: as in Finder, a drag onto another disk copies. Import a folder into a new iCloud workspace, or export one to a folder, from the File menu.
- **Handle big documents.** Large files open quickly and scroll smoothly; a very large one shows its start right away while the rest loads.
- **Stay up to date.** Markneat checks for a new version when it opens and every few hours, and the gear in the toolbar shows a dot when one is out. Settings ▸ Updates downloads and verifies it, then installs it when you choose, saving your changes and reopening where you were.

## Requirements

A Mac with Apple silicon, running macOS 26 or later.

## Build from source

```sh
./scripts/setup.sh
./scripts/run.sh
```

See [DEVELOPMENT.md](DEVELOPMENT.md) for everything else about building and working on Markneat.

## License

Markneat is licensed under the GNU General Public License v3.0. See [LICENSE.md](LICENSE.md).

/// The `Welcome.md` the first launch puts in "Notes". It describes what Markneat does today, so it changes along with
/// the features and shortcuts people can see.
enum WelcomeTemplate {
    static let fileName = "Welcome.md"

    /// Every template a release wrote before `markdown`, oldest first. Sync knows a Welcome note as untouched, and finds
    /// which template a note came from when it has no version of it agreed on, only among `versions`: without a shipped
    /// one here, that release's untouched note counts as edited (bringing back a Notes another Mac deleted), and edits
    /// made to it merge over the wrong lines.
    static let earlier: [String] = []

    /// Every template a release wrote, oldest first, ending with `markdown`.
    static let versions = earlier + [markdown]

    /// What a first launch writes now. Once a release (a `v*` tag) has shipped this text, add it to `earlier` before
    /// changing it.
    static let markdown = """
    # Welcome to Markneat

    Markneat is a Markdown editor for the Mac. Your files stay plain Markdown: anything you don't change is saved \
    exactly as it was written, and every change saves on its own.

    This note lives in **Notes**, an iCloud workspace Markneat keeps for you and syncs to your other Macs. Make more \
    from the menu under the sidebar, or open any folder of Markdown files with ⌘O.

    ## Getting around

    - ⌘N makes a new file, named after its first line as you write it
    - Type right in the rendered view: Return starts a new paragraph, and ⇧Return a new line in the same one
    - Drag or press ⌘A to select across paragraphs, lists, and tables; Esc selects whole blocks, and ⌘D duplicates them
    - Start a line with `# `, `> `, `- `, `1. `, or `[ ] ` to make a heading, quote, list, or task
    - Type `**bold**`, `*italic*`, `` `code` ``, `~~strike~~`, or `[text](url)` and it formats as you close it; \
    ⌘B, ⌘I, ⌘U, ⌘E, and ⇧⌘X style a selection
    - Type `/` on an empty line for a menu of blocks to add, or use the toolbar and the Format and Insert menus
    - ⌘K adds or edits a link, a click on one edits it, and ⌘-click opens it
    - Insert ▸ Footnote puts a footnote's marker where you are and its note at the end; ⌘-click a marker to see its \
    note, and click the note's ↩ to go back
    - Front matter shows as fields to edit and tags to add or remove, its `title` names the window, and ⇧Return starts \
    a new line in a value; type `/tags` to tag a note, `/frontmatter` to add a field, or click Edit YAML to change it \
    as written
    - In a list, Tab and ⇧Tab move an item in and out, and Return on an empty item ends the list
    - Drag a block by the handle beside it, or move it with ⌥⌘↑ and ⌥⌘↓
    - Type ```` ``` ```` and Return for a code block, and `---` and Return for a divider; ⌘Return leaves code
    - Code scrolls sideways, and HTML shows its source when you click into it
    - Paste or drop an image, or press ⇧⌘I, to add one beside your text; drag its corner to resize it
    - ⇧⌘T adds a table, as does typing `| a | b |` and Return; in one, Tab moves between cells, Return goes down a \
    row (or adds one at the end), and Format ▸ Table adds, removes, and aligns rows and columns
    - Copies paste as Markdown into plain text and as formatted text everywhere else
    - ⌘F finds in the open file, and ⌥⌘F replaces; ⇧⌘F searches every file in the workspace
    - Filter by Tags, beside the sidebar's search, lists only the notes carrying every tag you pick, and searches only them
    - ⇧⌘O opens a file by typing part of its name, the files you opened last listed first
    - ⌥⌘I shows the outline, whose headings take you to their sections; the bar under the file counts its words, and \
    those you've selected
    - ⌘P prints, and File ▸ Export as PDF… and Export as HTML… save copies to share, their footnotes numbered at \
    the end
    - In Finder, Space on a Markdown file shows it formatted, images and all, and its icon shows its first page
    - Writing Tools, in the menu when you Control-click a selection, proofread or rewrite it across paragraphs, and ⌘Z \
    undoes it all at once
    - Misspelled words are underlined as you type, outside code and links; Control-click one for suggestions, \
    ⌘; goes to the next, and Edit ▸ Spelling and Grammar turns checking off, or grammar on
    - Under each note's name, the sidebar shows its tags and a line Apple Intelligence writes about it on this Mac, or its \
    first sentence; rest the pointer on a note to see the whole line and every tag
    - Return renames what's selected in the sidebar, and ⌫ moves it to the Trash after asking; in the sidebar, ⌘Z \
    undoes a rename, a move, a copy, or a trip to the Trash
    - Drag files and folders in the sidebar to move them, or hold Option to copy; Move To and Copy To in their menu \
    send them to another workspace too. A moved note takes its images along, its links keep working, and links to it \
    from your other notes follow it, through renames too, Obsidian `[[wiki links]]` included
    - Drag files and folders between windows, or in from and out to Finder: as in Finder, a drag onto another disk \
    copies
    - File ▸ Import Folder into iCloud Workspace… copies a folder of notes in, and Export Workspace… copies one out
    - ⇧⌘L opens the iCloud workspace you used last
    - Settings ▸ iCloud chooses whether workspaces and settings sync, and its Sync Again puts a workspace this Mac \
    kept out of sync back in sync. A note changed on two Macs at once merges, or keeps the other Mac's version beside \
    it as a conflict copy
    - ⌘/ switches between the rendered view and the Markdown source, where the toolbar, the Format and Insert menus, \
    and their shortcuts work too, apart from Format ▸ Table and Exit Code Block
    - View ▸ Show All Files lists a folder's other files too
    - A very large file shows its start the moment it opens, and the rest once it's loaded: "Opening…" under it until then
    - ⌘, opens Settings, for the theme, fonts, line spacing, and column width; ⌘+ and ⌘− change the text size, and ⌘0 \
    puts it back
    - A dot on the Settings gear means a new version of Markneat is out; Markneat ▸ Check for Updates… looks right away

    ## Markdown at a glance

    - **Bold**, *italic*, ~~strikethrough~~, and `inline code`
    - [Links](https://markneat.af.codes), images, and footnotes[^1]
    - Numbered lists, quotes, tables, and code blocks

    Task lists track what's left:

    - [x] Open Markneat
    - [ ] Write something

    > Quotes stand apart from the text around them.

    | You type | You get |
    |---|---|
    | `# Title` | A heading |
    | `- Item` | A bulleted list |
    | `1. Item` | A numbered list |

    ```swift
    print("Code blocks keep their formatting")
    ```

    [^1]: A footnote says more without getting in the way.

    """
}

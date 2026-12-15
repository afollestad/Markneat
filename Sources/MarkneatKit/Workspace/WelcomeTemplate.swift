/// The `Welcome.md` the first launch puts in "Notes".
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

    Markneat is a Markdown editor for the Mac, iPhone, and iPad. Your files stay plain Markdown: anything you don't \
    change is saved exactly as it was written, and every change saves on its own.

    This note lives in **Notes**, an iCloud workspace Markneat keeps for you and syncs to your other devices. Make more \
    from the menu under the sidebar, or open any folder of Markdown files with Open (⌘O).

    ## Getting around

    - New File (⌘N) names a file after its first line as you write it
    - Type Markdown like `# `, `- `, or `**bold**` and it formats as you go; `/` on an empty line opens a menu of blocks
    - Show Source (⌘/) switches between the rendered view and the Markdown source
    - Drag a block by the handle beside it to move it
    - Link (⌘K) adds a link, or changes the one you're in
    - Search in the sidebar looks through every file in the workspace, and with a keyboard, ⇧⌘O opens one by name
    - Notes you move in the sidebar keep their images and links
    - Settings (⌘,) has themes, fonts, and iCloud sync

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

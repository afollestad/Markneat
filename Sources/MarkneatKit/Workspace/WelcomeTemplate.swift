/// The `Welcome.md` the first launch puts in "Notes". It describes what Markneat does today, so it changes along with
/// the features and shortcuts people can see.
enum WelcomeTemplate {
    static let fileName = "Welcome.md"

    static let markdown = """
    # Welcome to Markneat

    Markneat is a Markdown editor for the Mac. Your files stay plain Markdown: anything you don't change is saved \
    exactly as it was written.

    This note lives in **Notes**, a workspace Markneat keeps for you. Make more workspaces for other projects, or \
    open any folder of Markdown files.

    ## Markdown at a glance

    - **Bold**, *italic*, ~~strikethrough~~, and `inline code`
    - [Links](https://markneat.af.codes) and images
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

    """
}

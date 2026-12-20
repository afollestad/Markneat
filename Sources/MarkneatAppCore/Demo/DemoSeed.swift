#if DEBUG
import Foundation
import MarkneatKit

/// The scenes each app's `screenshots.sh` captures and `run.sh --demo` opens.
/// `scripts/lib/demo.sh` lists them too (`demo_scenes`, `watch_demo_scenes`), and `DemoModeTests` keeps the lists the same.
package enum DemoScene: String, CaseIterable {
    /// `Travel/Kyoto.md` rendered: its front matter, headings, styled text, lists and task boxes, a quote, highlighted
    /// code, a divider, and centered HTML.
    case showcase
    /// `Travel/Kyoto.md` rendered, its photo showing the outline and handle that resize it.
    case editing
    /// `Travel/Itinerary.md` rendered: tables in columns of their own, aligned, styled, and wrapping.
    case tables
    /// `Travel/Kyoto.md` in source mode: front matter, headings, emphasis, links, an image, inline code, lists, tasks,
    /// a quote, a table, a code block, a divider, and HTML.
    case source
    /// The watch's list of the Notes workspace: its Pinned and Recent notes, then its folders and notes.
    case notes

    /// The Mac's and iOS's, in the order their `screenshots.sh` capture them.
    package nonisolated static let editorScenes: [DemoScene] = [.showcase, .editing, .tables, .source]
    /// The watch's.
    package nonisolated static let watchScenes: [DemoScene] = [.notes, .showcase]

    /// The file the scene opens, in the Notes workspace.
    package var shownFile: String? {
        switch self {
        case .showcase, .editing, .source: "Travel/Kyoto.md"
        case .tables: "Travel/Itinerary.md"
        case .notes: nil
        }
    }
}

/// Fills the Notes workspace with a lived-in set of notes and opens the scene's file, if it has one. Every value is fixed,
/// so the light and dark captures of a scene match and one description fits both.
@MainActor
package enum DemoSeed {
    package static func seed(_ scene: DemoScene, into services: AppServices) throws {
        guard let root = services.workspaces.directory(for: .notes) else {
            throw CocoaError(.fileNoSuchFile)
        }
        for (path, text) in DemoNotes.files {
            try write(Data(text.utf8), to: path, in: root)
        }
        try write(DemoImage.garden(), to: DemoNotes.gardenImage, in: root)
        services.workspaceState.update(.internal(.notes)) { state in
            state.selectedFile = scene.shownFile
            state.expandedFolders = Set(scene.shownFile.map(WorkspacePaths.ancestors) ?? [])
            state.showsSource = scene == .source
            // Only here: the other scenes' sidebars, which the site crops, show no Pinned section.
            if scene == .notes {
                state.pinnedFiles = ["Travel/Kyoto.md", "Reading List.md"]
                state.recentFiles = ["Recipes/Miso Soup.md", "Travel/Itinerary.md", "Journal/2026-11-09.md"]
            }
        }
    }

    private static func write(_ data: Data, to path: String, in root: URL) throws {
        let url = WorkspacePaths.url(of: path, in: root)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url)
    }
}

/// The demo workspace's notes, beside the `Welcome.md` every Notes workspace starts with.
private enum DemoNotes {
    static let gardenImage = "Travel/assets/kyoto-garden.png"

    static let files: [(path: String, text: String)] = [
        ("Travel/Kyoto.md", kyoto),
        ("Travel/Itinerary.md", itinerary),
        ("Travel/Lisbon.md", """
        ---
        tags: [travel, portugal]
        ---

        # Lisbon long weekend

        - Tram 28 early, before the queues
        - Pastéis at the bakery by the monastery
        - Sunset from the *miradouro* above Alfama

        """),
        ("Journal/2026-11-02.md", """
        ---
        tags: [journal]
        ---

        # Sunday, November 2

        Repotted the fig and finally fixed the squeaky gate. Started *The Overstory* again.

        """),
        ("Journal/2026-11-09.md", """
        ---
        tags: [journal, cooking]
        ---

        # Sunday, November 9

        Long walk along the river. Made miso soup from the new recipe; it needs more ginger.

        """),
        ("Recipes/Miso Soup.md", """
        ---
        tags: [recipes, japan]
        ---

        # Miso soup

        1. Warm 4 cups of dashi without boiling it.
        2. Add tofu and wakame, then 3 tbsp of miso through a strainer.
        3. Finish with scallions.

        """),
        ("Recipes/Sourdough.md", """
        ---
        tags: [recipes, baking]
        ---

        # Sourdough

        Feed the starter the night before. **Bake at 250 °C** for 20 minutes covered, then 25 uncovered.

        """),
        ("Reading List.md", """
        ---
        tags: [books]
        ---

        # Reading list

        - [x] *The Overstory*, Richard Powers
        - [ ] *Braiding Sweetgrass*, Robin Wall Kimmerer
        - [ ] *A Psalm for the Wild-Built*, Becky Chambers

        """)
    ]

    static let itinerary = """
    ---
    tags: [travel, japan]
    ---

    # Japan itinerary

    Two weeks, three cities, one rail pass. Times are local, and **bold** days need tickets booked ahead.

    | Day | City | Plan | Stay |
    | :-: | :--- | :--- | ---: |
    | 1 | Tokyo | Land at Haneda, *Shibuya* crossing at night | ¥18,000 |
    | 2 | Tokyo | **teamLab Planets**, then Tsukiji's outer market for lunch | ¥18,000 |
    | 5 | Hakone | Ropeway over Owakudani<br>Onsen in the evening | ¥42,000 |
    | 7 | Kyoto | Fushimi Inari before 7 a.m. | ¥21,500 |
    | 10 | Nara | Day trip: Tōdai-ji and the deer park | — |
    | 13 | Osaka | Dōtonbori, and `takoyaki` by the canal | ¥16,800 |

    ## Trains

    | From | To | Train | Time |
    | --- | --- | --- | --: |
    | Tokyo | Odawara | Kodama 711 | 1 h 10 m |
    | Odawara | Kyoto | Hikari 643 | 2 h 5 m |
    | Kyoto | Shin-Osaka | Nozomi 21 | 15 m |

    """

    static let kyoto = """
    ---
    title: Kyoto in November
    tags: [travel, japan]
    ---

    # Kyoto in November

    Five days for the **autumn leaves**, slow mornings, and as many *temples* as our feet allow. Bookings are in the \
    [shared folder](https://example.com/kyoto), and the rail pass covers the airport train.

    ![Maple leaves over the garden pond](assets/kyoto-garden.png)

    ## Plan

    1. **Day 1:** Arrive, check in near `Shijo`, and walk the Kamo River at dusk.
    2. **Day 2:** Fushimi Inari before 7 a.m., then Tofuku-ji for the maples.
    3. **Day 3:** The Arashiyama bamboo grove, and the Sagano line back.

    ## Packing

    - [x] Rail pass voucher
    - [x] Power adapter
    - [ ] Rain jacket

    > The leaves peak in the third week of November, so book the garden tickets early.

    ## Budget

    | Item | Yen | Notes |
    | :--- | ---: | --- |
    | Ryokan, 2 nights | 64,000 | Breakfast included |
    | Rail pass | 29,650 | 7 days |

    ## Trains

    ```swift
    let trains = [("Kyoto", "Arashiyama", "08:12"), ("Arashiyama", "Kyoto", "16:40")]
    for (from, to, time) in trains {
        print("\\(time)  \\(from) → \\(to)") // the Sagano line is slower
    }
    ```

    ---

    <p align="center"><em>See you on the <b>Philosopher's Path</b>.</em></p>

    """
}
#endif

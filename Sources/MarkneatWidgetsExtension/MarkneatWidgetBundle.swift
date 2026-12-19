import MarkneatWidgets
import SwiftUI
import WidgetKit

@main
struct MarkneatWidgetBundle: WidgetBundle {
    var body: some Widget {
        RecentNotesWidget()
        PinnedNotesWidget()
        NewNoteWidget()
        NewNoteControl()
    }
}

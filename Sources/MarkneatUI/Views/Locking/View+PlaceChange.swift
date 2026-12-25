import MarkneatAppCore
import SwiftUI

extension View {
    /// What each platform's `onPlaceChange` tells `changed` with.
    func onFirstAndEachChange(
        of place: NotesUnlockModel.Place, departures: Int, _ changed: @escaping (NotesUnlockModel.Place, Bool) -> Void
    ) -> some View {
        onAppear { changed(place, true) }
            .onChange(of: PlaceAndDepartures(place: place, departures: departures)) { _, now in changed(now.place, false) }
    }
}

private struct PlaceAndDepartures: Equatable {
    let place: NotesUnlockModel.Place
    let departures: Int
}

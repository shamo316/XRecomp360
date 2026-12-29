import XRecomp360Core
import SwiftUI

/// Which version of the app made a finished game, and quietly that it can be made again with a newer one.
struct MadeWithLine: View {
    let made: GameVersion

    var body: some View {
        Text([made.text, made.hint(running: Bundle.main.appVersion)].compactMap { $0 }.joined(separator: ". "))
            .font(.callout).foregroundStyle(.secondary).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("made.with")
    }
}

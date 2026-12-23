import AppKit
import SwiftUI

/// The Sidechain wordmark of the top bar: the white artwork the build puts in the app bundle
/// (`Assets/sidechain-wordmark-white.png`, as `Wordmark.png`). Run without a bundle (`swift run`),
/// the name is set in type instead.
struct Wordmark: View {
    /// Width over height of the artwork.
    static let aspectRatio: CGFloat = 1200.0 / 257.0

    /// Read once: the artwork does not change while the app runs.
    private static let artwork: NSImage? = Bundle.main.url(forResource: "Wordmark", withExtension: "png")
        .flatMap { NSImage(contentsOf: $0) }

    var body: some View {
        Group {
            if let artwork = Self.artwork {
                Image(nsImage: artwork)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(Self.aspectRatio, contentMode: .fit)
            } else {
                Text(verbatim: "SIDECHAIN")
                    .font(.system(size: 20, weight: .black, design: .rounded).italic())
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Sidechain")
        .accessibilityAddTraits(.isHeader)
    }
}

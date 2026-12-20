// Huske sets type in the system's own faces (DESIGN.md, "Água parada"):
//
//   ui       SF Pro: the interface, every label, button and setting.
//   reading  New York: what people said (transcripts, excerpts).
//   figures  SF Pro with tabular digits: time and numbers that tick, so a
//            running clock never jitters sideways.
//   code     SF Mono: commands, paths and engine output, and nothing else.
//
// Nothing is bundled or registered at launch: the system faces are already
// loaded, hint perfectly at every size, and follow the person's settings.

import SwiftUI

extension Font {
    /// SF Pro: the interface.
    static func ui(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight)
    }

    /// New York: what people said.
    static func reading(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight, design: .serif)
    }

    /// SF Pro with tabular digits: clocks, durations, levels, counts.
    static func figures(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight).monospacedDigit()
    }

    /// SF Mono: commands, paths and engine output.
    static func code(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight, design: .monospaced)
    }
}

import Combine

/// An input level from 0 to 1 that changes about 30 times a second.
///
/// It is an object of its own so that only the meter drawing it redraws: published by a
/// recorder or controller, every step would redraw each view that observes their state.
@MainActor
public final class AudioLevel: ObservableObject {
    @Published public internal(set) var value: Float

    public init(_ value: Float = 0) {
        self.value = value
    }
}

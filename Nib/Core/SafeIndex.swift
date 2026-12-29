nonisolated extension Array {
    /// Nil outside the array, instead of a crash.
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}

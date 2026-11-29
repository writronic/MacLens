nonisolated enum PlaybackOptions {
    static let slideshowInterval = Option<Double>("slideshowInterval", 5.0, in: 1...120)
    static let autoplayMotionPhotos = Option<Bool>("autoplayMotionPhotos", false)
    static let presets: [Double] = [2, 5, 10, 20, 30, 60, 90, 120]
}

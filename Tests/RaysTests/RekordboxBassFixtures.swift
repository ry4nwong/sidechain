import Foundation
@testable import RaysTempo

/// The bass of every bar of five real tracks, as rekordbox 7.2.18 stored it (the mean of the low band
/// of its three-band waveform over each bar, rounded to a tenth), and the parts the rule in
/// `RekordboxSections` gives them. Measurements only: no audio and no file of the tracks is here.
///
/// The drop times are the ones the tracks' owner hears (bar numbers are 1-based):
/// - Robo Kitty: drop from bar 25 to bar 45 (the rule ends it one bar early, at 44).
/// - his name is (VIP): drops from bar 34 to 58 and from bar 70 to 86 (the rule starts the first one
///   bar early, at 33, and ends the second one bar early, at 85).
/// - Daydreamer: drops at bars 65 and 131. Bars 115–122 have bass but are a lead-in, not a drop.
/// - Bird Phone: drops at bars 25 and 65.
/// - STRANGERS: the real drops start at bars 49 and 105. Its build is as heavy as its drop, so the
///   rule calls the build a drop from bar 33: a known miss that is deliberately left as it is.
enum RekordboxBassFixtures {
    struct Track {
        let name: String
        let bass: [Double]
        /// (first bar of a stretch, 1-based, and its part), in order.
        let spans: [(bar: Int, part: TrackPart)]
    }

    static let roboKitty = Track(
        name: "roboKitty",
        bass: [
            12.4, 7.0, 6.4, 5.1, 4.1, 3.3, 13.8, 18.1, 26.7, 24.8, 26.0, 25.2, 25.3, 23.7, 25.8, 23.5,
            31.1, 27.8, 22.9, 23.1, 36.5, 41.1, 54.0, 26.7, 55.5, 57.4, 62.2, 49.7, 61.6, 94.8, 68.7, 79.9,
            69.5, 94.9, 67.6, 25.1, 63.4, 80.3, 70.2, 79.1, 68.1, 81.7, 74.7, 32.5, 22.3, 15.7, 1.5, 0.0,
            0, 0, 0, 0,
        ],
        spans: [(1, .breakdown), (17, .build), (25, .drop), (44, .breakdown)])

    static let hisNameIs = Track(
        name: "hisNameIs",
        bass: [
            36.4, 29.2, 31.6, 41.3, 35.8, 26.2, 19.9, 22.3, 5.9, 1.4, 1.7, 3.3, 9.4, 16.8, 25.6, 21.4,
            49.2, 49.4, 48.6, 49.3, 54.3, 49.0, 44.5, 25.9, 10.4, 10.2, 12.5, 13.5, 18.6, 25.5, 30.0, 28.3,
            51.1, 66.2, 68.9, 72.5, 72.7, 80.4, 72.7, 86.2, 46.2, 42.7, 72.3, 70.7, 68.8, 65.9, 69.0, 68.9,
            62.3, 22.3, 67.2, 66.0, 64.3, 44.0, 66.6, 66.9, 50.3, 43.6, 41.2, 42.8, 44.8, 53.2, 58.3, 65.1,
            47.5, 32.9, 36.8, 29.7, 27.5, 55.3, 84.7, 65.3, 76.5, 82.3, 83.5, 73.7, 54.4, 58.0, 72.2, 65.8,
            62.4, 75.2, 72.0, 72.5, 37.9, 1.9, 4.5, 10.1, 11.5, 2.6, 8.0, 6.9, 5.4, 7.1, 6.6, 2.9,
            8.8, 2.1, 4.5, 1.8,
        ],
        spans: [(1, .breakdown), (25, .build), (33, .drop), (58, .breakdown), (62, .build), (70, .drop), (85, .breakdown)])

    static let daydreamer = Track(
        name: "daydreamer",
        bass: [
            0.0, 0, 0, 0, 0, 0, 0, 0, 1.4, 2.6, 0.5, 1.2, 0.4, 0.1, 0.1, 0.1,
            3.1, 1.4, 0.9, 2.2, 0.3, 0.0, 0.2, 0.0, 6.0, 4.7, 7.0, 3.2, 7.2, 5.6, 4.0, 3.4,
            6.6, 6.8, 6.2, 5.1, 5.7, 7.6, 6.0, 4.1, 4.7, 5.5, 7.3, 0.8, 3.2, 6.0, 2.2, 1.0,
            6.0, 1.2, 2.0, 1.5, 8.7, 2.1, 4.6, 3.6, 6.5, 6.2, 7.1, 10.7, 14.7, 20.9, 28.1, 8.8,
            45.5, 40.9, 42.8, 40.6, 39.5, 41.8, 41.1, 44.8, 45.4, 41.6, 40.2, 41.0, 38.2, 41.5, 43.9, 12.1,
            0.9, 0.4, 4.2, 4.8, 6.2, 5.8, 4.3, 4.6, 2.7, 3.0, 6.2, 6.6, 7.9, 5.7, 5.2, 8.6,
            4.3, 4.4, 4.9, 5.3, 7.2, 0.6, 3.2, 6.0, 2.2, 1.0, 5.9, 1.3, 2.1, 1.6, 8.5, 2.1,
            4.5, 9.7, 30.6, 29.5, 31.9, 33.6, 28.9, 31.6, 31.9, 28.2, 7.6, 8.6, 11.8, 16.6, 18.0, 22.8,
            30.0, 8.2, 46.1, 44.0, 43.5, 38.6, 35.1, 39.3, 39.6, 42.6, 44.8, 36.6, 37.2, 40.0, 37.0, 40.2,
            43.6, 12.1, 2.1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
        ],
        spans: [(1, .breakdown), (57, .build), (65, .drop), (80, .breakdown), (115, .build), (131, .drop), (146, .breakdown)])

    static let birdPhone = Track(
        name: "birdPhone",
        bass: [
            0.0, 0.0, 0, 0.0, 0.0, 0.0, 0.0, 0.1, 0.2, 0.2, 0.2, 0.2, 0.2, 0.7, 1.8, 2.1,
            20.3, 18.5, 18.0, 17.7, 29.0, 26.4, 29.6, 3.3, 55.1, 56.9, 53.6, 55.5, 54.0, 57.1, 55.4, 44.9,
            41.3, 53.9, 55.1, 57.0, 43.3, 54.0, 53.9, 50.6, 4.8, 0.0, 0.0, 0.0, 0.0, 0.0, 0.1, 0.1,
            0.6, 0.5, 1.0, 0.5, 1.6, 1.3, 3.4, 0.1, 0, 0, 0.2, 1.3, 1.8, 9.5, 1.5, 6.2,
            40.9, 56.1, 52.5, 51.7, 43.7, 54.1, 51.4, 60.6, 35.0, 5.5, 59.7, 57.7, 55.4, 68.0, 58.5, 57.3,
            57.4, 62.0, 0.6, 0.9, 0.2, 0.9, 0.2, 0.9, 0, 0.8, 0.9, 0.3, 0.4, 1.0, 1.4, 0.2,
            0, 0, 0, 0,
        ],
        spans: [(1, .breakdown), (17, .build), (25, .drop), (41, .breakdown), (57, .build), (65, .drop), (83, .breakdown)])

    static let strangers = Track(
        name: "strangers",
        bass: [
            0, 0, 0, 0.0, 0, 0, 0, 5.2, 5.0, 5.9, 9.3, 4.6, 1.8, 6.1, 3.2, 11.0,
            9.7, 8.5, 8.5, 9.2, 9.0, 11.3, 7.9, 18.8, 16.5, 15.9, 12.5, 21.5, 17.7, 19.8, 16.2, 42.9,
            53.7, 61.6, 50.0, 54.5, 49.9, 58.7, 51.3, 56.7, 71.5, 74.8, 74.0, 75.9, 68.0, 66.0, 72.7, 22.2,
            58.2, 56.5, 56.4, 50.6, 88.4, 77.0, 59.8, 51.2, 39.3, 55.6, 68.1, 68.1, 49.3, 61.9, 67.3, 75.6,
            29.8, 30.3, 10.4, 0.3, 0, 0.7, 0.0, 8.7, 11.4, 5.3, 12.9, 15.1, 8.3, 5.8, 13.9, 11.3,
            14.1, 16, 13.9, 16.0, 17.4, 19.1, 23.5, 43.1, 53.7, 62.1, 49.7, 55.5, 51.2, 58.6, 48.8, 56.6,
            73.6, 72.8, 74.8, 74.6, 66.8, 67.3, 72.1, 21.3, 49.6, 60.5, 56.7, 51.5, 58.4, 64.8, 61.5, 49.6,
            41.8, 56.0, 70.1, 68.8, 45.7, 54.6, 64.7, 76.5, 31.2, 32.6, 8.4, 0.3, 0, 0, 0, 0,
            0, 0, 0, 0,
        ],
        spans: [(1, .breakdown), (25, .build), (33, .drop), (65, .breakdown), (81, .build), (89, .drop), (121, .breakdown)])

    static let all = [roboKitty, hisNameIs, daydreamer, birdPhone, strangers]
}

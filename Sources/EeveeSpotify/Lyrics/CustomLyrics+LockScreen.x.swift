import Foundation
import MediaPlayer
import Orion

private final class LockScreenLyricsController {
    static let shared = LockScreenLyricsController()

    private var timer: Timer?
    private var originalArtist: String?
    private var lastDisplayedLine: String?
    private var lastTrackId: String?
    private var lastInfoTimestamp = Date()

    private let tickInterval: TimeInterval = 0.25
    private let maxLineChars = 30
    private let breakThresholdMs = 4000

    func notifyNowPlayingUpdated() {
        lastInfoTimestamp = Date()
    }

    func start() {
        guard timer == nil else { return }
        DispatchQueue.main.async {
            self.timer = Timer.scheduledTimer(withTimeInterval: self.tickInterval, repeats: true) { [weak self] _ in
                self?.tick()
            }
        }
    }

    private func tick() {
        let center = MPNowPlayingInfoCenter.default()
        guard var info = center.nowPlayingInfo else { return }

        let rate = (info[MPNowPlayingInfoPropertyPlaybackRate] as? Double) ?? 0.0
        guard rate > 0.0 else {
            restoreArtistIfNeeded(in: &info, center: center)
            return
        }

        guard let trackId = KaraokePlaybackTracker.shared.playerReportedTrackId(),
              !trackId.isEmpty,
              let lyricsDto = KaraokeLyricsStore.shared.lyrics(forTrackId: trackId),
              !lyricsDto.lines.isEmpty else {
            restoreArtistIfNeeded(in: &info, center: center)
            return
        }

        if lastTrackId != trackId {
            lastTrackId = trackId
            originalArtist = nil
            lastDisplayedLine = nil
        }

        if originalArtist == nil, let currentArtist = info[MPMediaItemPropertyArtist] as? String {
            if currentArtist != lastDisplayedLine {
                originalArtist = currentArtist
            }
        }

        let elapsed = (info[MPNowPlayingInfoPropertyElapsedPlaybackTime] as? Double) ?? 0.0
        let currentSec = elapsed + Date().timeIntervalSince(lastInfoTimestamp) * rate
        let currentMs = Int(currentSec * 1000.0)

        guard let activeLine = findActiveLine(in: lyricsDto, atMs: currentMs) else {
            restoreArtistIfNeeded(in: &info, center: center)
            return
        }

        if activeLine != lastDisplayedLine {
            lastDisplayedLine = activeLine
            info[MPMediaItemPropertyArtist] = activeLine
            center.nowPlayingInfo = info
        }
    }

    private func findActiveLine(in dto: KaraokeLyricsDto, atMs currentMs: Int) -> String? {
        let lines = dto.lines
        var activeIndex: Int?
        for (idx, line) in lines.enumerated() {
            if line.startTimeMs <= currentMs {
                activeIndex = idx
            } else {
                break
            }
        }

        guard let idx = activeIndex else { return nil }
        let line = lines[idx]
        let text = line.words.map { $0.text }.joined().trimmingCharacters(in: CharacterSet.whitespacesAndNewlines)

        let nextStartMs = (idx + 1 < lines.count) ? lines[idx + 1].startTimeMs : (line.startTimeMs + breakThresholdMs)
        let gapMs = nextStartMs - line.startTimeMs

        if text.isEmpty || (gapMs > breakThresholdMs && currentMs - line.startTimeMs > breakThresholdMs) {
            return nil
        }

        return chunkLineIfNeeded(text)
    }

    private func chunkLineIfNeeded(_ text: String) -> String {
        guard text.count > maxLineChars else { return text }
        let words = text.split(separator: " ")
        var current = ""
        for word in words {
            if current.isEmpty {
                current = String(word)
            } else if current.count + 1 + word.count <= maxLineChars {
                current += " " + word
            } else {
                break
            }
        }
        return current.isEmpty ? String(text.prefix(maxLineChars)) : current
    }

    private func restoreArtistIfNeeded(in info: inout [String: Any], center: MPNowPlayingInfoCenter) {
        guard let savedArtist = originalArtist, lastDisplayedLine != nil else { return }
        info[MPMediaItemPropertyArtist] = savedArtist
        lastDisplayedLine = nil
        center.nowPlayingInfo = info
    }
}

class LockScreenLyricsCenterHook: ClassHook<MPNowPlayingInfoCenter> {
    typealias Group = BaseLyricsGroup

    func setNowPlayingInfo(_ info: [String: Any]?) {
        LockScreenLyricsController.shared.notifyNowPlayingUpdated()
        LockScreenLyricsController.shared.start()
        orig.setNowPlayingInfo(info)
    }
}

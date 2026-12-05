import Foundation

enum Pad: String, Codable { case f = "F", j = "J" }
enum Edge: String, Codable { case down, up }
enum StopReason: String, Codable { case songEnd, rangeEnd, manual, focusLost, quit, interrupted }

struct Track: Codable, Equatable {
    var title: String
    var sourceSHA256: String
}

struct KeyEvent: Codable {
    let sequence: Int
    let key: Pad
    let edge: Edge
    let songMs: Double
    let eventUptimeSeconds: Double
}

struct Press: Codable {
    let key: Pad
    let downMs: Double
    let upMs: Double?
    let durationMs: Double?
    // For an unfinished press this is a lower bound, not an inferred key-up.
    let observedDurationMs: Double
}

struct Take: Codable {
    let schemaVersion: Int
    let id: UUID
    let startedAt: Date
    let track: Track
    let songDurationMs: Double
    let songZeroUptimeSeconds: Double
    let deviceStartSeconds: Double
    let stopReason: StopReason
    let recordedFromMs: Double?
    let recordedUntilMs: Double
    let events: [KeyEvent]
    let presses: [Press]
}

struct Capture {
    let id = UUID()
    let startedAt = Date()
    let track: Track
    let durationMs: Double
    let zero: Double
    let deviceStart: Double
    let rangeMs: ClosedRange<Double>
    private(set) var events: [KeyEvent] = []
    private(set) var held: [Pad: Double] = [:]

    init(track: Track, durationMs: Double, zero: Double, deviceStart: Double, rangeMs: ClosedRange<Double>? = nil) {
        self.track = track
        self.durationMs = durationMs
        self.zero = zero
        self.deviceStart = deviceStart
        self.rangeMs = rangeMs ?? 0...durationMs
    }

    var startUptime: Double { zero + rangeMs.lowerBound / 1000 }
    var endUptime: Double { zero + rangeMs.upperBound / 1000 }

    @discardableResult
    mutating func input(_ key: Pad, edge: Edge, uptime: Double, repeatEvent: Bool = false) -> Bool {
        guard !repeatEvent, uptime >= startUptime, uptime <= endUptime else { return false }
        let ms = songTime(at: uptime)
        switch edge {
        case .down:
            guard held[key] == nil else { return false }
            held[key] = ms
        case .up:
            guard let start = held[key], ms >= start else { return false }
            held.removeValue(forKey: key)
        }
        events.append(KeyEvent(sequence: events.count + 1, key: key, edge: edge, songMs: ms, eventUptimeSeconds: uptime))
        return true
    }

    func finish(_ reason: StopReason, uptime: Double) -> Take {
        let end = max(songTime(at: uptime), events.last?.songMs ?? rangeMs.lowerBound)
        var pairs: [(Pad, Double, Double?)] = []
        var active: [Pad: Int] = [:]
        for event in events {
            if event.edge == .down {
                active[event.key] = pairs.count
                pairs.append((event.key, event.songMs, nil))
            } else if let i = active.removeValue(forKey: event.key) {
                pairs[i].2 = event.songMs
            }
        }
        let presses = pairs.map { key, down, up in
            Press(key: key, downMs: down, upMs: up, durationMs: up.map { $0 - down }, observedDurationMs: (up ?? end) - down)
        }
        return Take(schemaVersion: 1, id: id, startedAt: startedAt, track: track, songDurationMs: durationMs,
                    songZeroUptimeSeconds: zero, deviceStartSeconds: deviceStart, stopReason: reason,
                    recordedFromMs: rangeMs.lowerBound, recordedUntilMs: end, events: events, presses: presses)
    }

    private func songTime(at uptime: Double) -> Double {
        if uptime <= startUptime { return rangeMs.lowerBound }
        if uptime >= endUptime { return rangeMs.upperBound }
        return min(rangeMs.upperBound, max(rangeMs.lowerBound, (uptime - zero) * 1000))
    }
}

private func median(_ sortedOrNot: [Double]) -> Double? {
    let a = sortedOrNot.sorted(), n = a.count
    guard n > 0 else { return nil }
    return (a[(n - 1) / 2] + a[n / 2]) / 2
}

private struct Gesture {
    let take: UUID
    let start: Double
    let presses: [Press]
}

struct Moment: Encodable {
    let songMs: Double
    let matchingTakes, coveredTakes: Int
    let fOnly, jOnly, fjTogether: Int
    let medianFDurationMs, medianJDurationMs: Double?
    let matchingTakeIDs: [UUID]
}

struct Reference: Encodable {
    let schemaVersion = 1
    let track: Track
    let nonemptyTakes: Int
    let matchWindowMs: Double
    let chordWindowMs: Double
    let moments: [Moment]
}

enum Comparison {
    static let tolerance = 45.0, chordWindow = 30.0

    private static func gestures(_ t: Take) -> [Gesture] {
        var result: [Gesture] = []
        var i = 0
        while i < t.presses.count {
            let first = t.presses[i]
            var group = [first]
            i += 1
            if i < t.presses.count {
                let next = t.presses[i]
                if next.key != first.key, next.downMs - first.downMs <= chordWindow,
                   next.downMs <= (first.upMs ?? t.recordedUntilMs) {
                    group.append(next)
                    i += 1
                }
            }
            result.append(Gesture(take: t.id, start: first.downMs, presses: group))
        }
        return result
    }

    // One-to-one, order-preserving alignment. Each take can vote once per moment.
    // Sparse matching only visits nearby attacks. Fenwick prefixes choose the longest
    // alignment, then the lowest total timing error when several alignments tie.
    private struct Link {
        let count: Int, error: Double, group: Int, note: Int, previous: Int
    }
    private static func align(_ centers: [Double], _ notes: [Gesture]) -> [Int: Int] {
        var links = [Link(count: 0, error: 0, group: -1, note: -1, previous: 0)]
        var best = Array(repeating: 0, count: centers.count + 1)
        func better(_ a: Int, _ b: Int) -> Int {
            if links[a].count != links[b].count { return links[a].count > links[b].count ? a : b }
            return links[a].error < links[b].error ? a : b
        }
        func prefix(_ limit: Int) -> Int {
            var i = limit, answer = 0
            while i > 0 { answer = better(answer, best[i]); i -= i & -i }
            return answer
        }
        var lo = 0
        for (n, note) in notes.enumerated() {
            while lo < centers.count && centers[lo] < note.start - tolerance { lo += 1 }
            var j = lo
            let first = links.count
            while j < centers.count && centers[j] <= note.start + tolerance {
                let prev = prefix(j)
                links.append(Link(count: links[prev].count + 1, error: links[prev].error + abs(centers[j] - note.start),
                                  group: j, note: n, previous: prev))
                j += 1
            }
            for candidate in first..<links.count {
                var i = links[candidate].group + 1
                while i < best.count { best[i] = better(candidate, best[i]); i += i & -i }
            }
        }
        var answer: [Int: Int] = [:], i = prefix(centers.count)
        while i != 0 { answer[links[i].note] = links[i].group; i = links[i].previous }
        return answer
    }

    static func make(track: Track, takes: [Take]) -> Reference {
        let takes = takes.filter { !$0.presses.isEmpty }.sorted {
            if $0.presses.count != $1.presses.count { return $0.presses.count > $1.presses.count }
            return $0.startedAt == $1.startedAt ? $0.id.uuidString < $1.id.uuidString : $0.startedAt < $1.startedAt
        }
        var groups: [[Gesture]] = []
        func center(_ g: [Gesture]) -> Double { median(g.map(\.start))! }
        for take in takes {
            let notes = gestures(take)
            let matches = align(groups.map(center), notes)
            for (i, note) in notes.enumerated() {
                if let j = matches[i] { groups[j].append(note) } else { groups.append([note]) }
            }
            groups.sort { center($0) < center($1) }
        }
        let moments = groups.map { group -> Moment in
            let t = center(group), ids = Set(group.map(\.take))
            let covered = takes.filter {
                ids.contains($0.id) || (($0.recordedFromMs ?? 0) <= t && t <= $0.recordedUntilMs)
            }.count
            let single = group.filter { $0.presses.count == 1 }
            let presses = group.flatMap(\.presses)
            return Moment(songMs: t, matchingTakes: ids.count, coveredTakes: covered,
                          fOnly: single.filter { $0.presses[0].key == .f }.count,
                          jOnly: single.filter { $0.presses[0].key == .j }.count,
                          fjTogether: group.count - single.count,
                          medianFDurationMs: median(presses.filter { $0.key == .f }.compactMap(\.durationMs)),
                          medianJDurationMs: median(presses.filter { $0.key == .j }.compactMap(\.durationMs)),
                          matchingTakeIDs: group.map(\.take))
        }
        return Reference(track: track, nonemptyTakes: takes.count, matchWindowMs: tolerance, chordWindowMs: chordWindow, moments: moments)
    }
}

struct Library {
    let folder: URL
    let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }()
    init(songFolder: URL) {
        folder = songFolder.appendingPathComponent("user-beat-recording", isDirectory: true)
    }

    func prepareFolder() throws {
        let fm = FileManager.default
        do { try fm.createDirectory(at: folder, withIntermediateDirectories: false) }
        catch let error as CocoaError where error.code == .fileWriteFileExists {
            var isDirectory: ObjCBool = false
            guard fm.fileExists(atPath: folder.path, isDirectory: &isDirectory), isDirectory.boolValue else { throw error }
        }
        guard fm.isWritableFile(atPath: folder.path) else { throw CocoaError(.fileWriteNoPermission) }
    }

    func load() throws -> [Take] {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let files: [URL]
        do { files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile { return [] }
        return try files.filter { $0.lastPathComponent.hasPrefix("take-") && $0.pathExtension == "json" }
            .map { try decoder.decode(Take.self, from: Data(contentsOf: $0)) }
    }
    func save(_ take: Take) throws {
        try prepareFolder()
        let stamp = ISO8601DateFormatter().string(from: take.startedAt).replacingOccurrences(of: ":", with: "-")
        let path = folder.appendingPathComponent("take-\(stamp)-\(take.id.uuidString).json")
        try encoder.encode(take).write(to: path, options: .atomic)
    }
    func summarize(_ track: Track) throws -> Reference {
        let reference = Comparison.make(track: track, takes: try load())
        try encoder.encode(reference).write(to: folder.appendingPathComponent("参考汇总.json"), options: .atomic)
        return reference
    }
}

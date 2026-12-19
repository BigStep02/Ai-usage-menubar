import Foundation

// 사용량 계산. 화면과 분리해 두어 --dump 로 시험할 수 있다.

struct Entry { var t: Double; var fresh: Double; var cached: Double; var cost: Double }
struct Official: Decodable { var t, five, fiveReset, week, weekReset: Double }
struct WorkerRow: Decodable { var t: Double; var worker: String; var fresh, cached: Double }

struct Limit: Codable {
    var percent: Double?          // nil = 알 수 없음
    var estimated = false         // true = 공식 값 이후를 토큰 기록으로 계산
    var stale = false             // 공식 확인이 너무 오래됨
    var reset: Double?
    var fresh = 0.0
    var cached = 0.0
}
struct CodexLimit: Codable { var percent, minutes, reset: Double }
struct Snapshot: Codable {
    var now = 0.0
    var five = Limit(), week = Limit()
    var officialAt: Double?
    var codexToday = 0.0, codexCached = 0.0
    var codexLimits: [CodexLimit] = []
    var codexLimitsAt: Double?
    var geminiToday = 0.0, geminiWeek = 0.0, geminiReset = 0.0
}

let fiveHours = 5 * 3600.0, oneWeek = 7 * 86400.0

/// 클로드 기록(JSONL)을 새로 늘어난 부분만 이어서 읽는다.
final class ClaudeLog {
    private let dir: URL
    private var offsets: [String: UInt64] = [:]
    private var entries: [String: Entry] = [:]
    init(_ dir: URL) { self.dir = dir }

    private static let iso: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]; return f
    }()

    /// 모델별 상대 비용(오퍼스 = 1). 공식 값이 아닌 가정이며, 공식 사용률로 배율을 다시 맞춘다.
    private static func weight(_ model: String) -> Double {
        if model.contains("haiku") { return 0.2 }
        if model.contains("sonnet") { return 0.6 }
        return 1
    }

    func read(since: Double) -> [Entry] {
        let keys: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey]
        let files = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: keys)
        while let url = files?.nextObject() as? URL {
            guard url.pathExtension == "jsonl", let v = try? url.resourceValues(forKeys: Set(keys)),
                  (v.contentModificationDate?.timeIntervalSince1970 ?? 0) >= since else { continue }
            readNew(url, size: UInt64(v.fileSize ?? 0))
        }
        entries = entries.filter { $0.value.t >= since }
        return entries.values.sorted { $0.t < $1.t }
    }

    private func readNew(_ url: URL, size: UInt64) {
        var start = offsets[url.path] ?? 0
        if size < start { start = 0 }
        guard size > start, let h = try? FileHandle(forReadingFrom: url) else { return }
        defer { try? h.close() }
        guard (try? h.seek(toOffset: start)) != nil, let data = try? h.readToEnd(),
              let end = data.lastIndex(of: 10) else { return }   // 쓰는 중인 마지막 줄은 다음에 읽는다
        offsets[url.path] = start + UInt64(end - data.startIndex + 1)
        let mark = Data("\"usage\"".utf8)
        for line in data[...end].split(separator: 10) where line.range(of: mark) != nil { add(Data(line)) }
    }

    private func add(_ line: Data) {
        guard let d = try? JSONSerialization.jsonObject(with: line) as? [String: Any], d["type"] as? String == "assistant",
              let m = d["message"] as? [String: Any], let u = m["usage"] as? [String: Any],
              let id = m["id"] as? String, let ts = d["timestamp"] as? String,
              let t = Self.iso.date(from: ts)?.timeIntervalSince1970 else { return }
        func n(_ o: [String: Any]?, _ k: String) -> Double { (o?[k] as? NSNumber)?.doubleValue ?? 0 }
        let input = n(u, "input_tokens"), out = n(u, "output_tokens")
        let write = n(u, "cache_creation_input_tokens"), hit = n(u, "cache_read_input_tokens")
        let hour = n(u["cache_creation"] as? [String: Any], "ephemeral_1h_input_tokens")
        let cost = (input + 1.25 * (write - hour) + 2 * hour + 0.1 * hit + 5 * out) * Self.weight(m["model"] as? String ?? "")
        let e = Entry(t: t, fresh: input + write + out, cached: hit, cost: cost)
        let key = id + "|" + (d["requestId"] as? String ?? "")
        // 같은 응답이 여러 줄로 기록되므로 가장 큰 값 하나만 남긴다.
        if let old = entries[key], old.fresh >= e.fresh { return }
        entries[key] = e
    }
}

func readLines<T: Decodable>(_ url: URL, _ type: T.Type) -> [T] {
    guard let data = try? Data(contentsOf: url) else { return [] }
    let dec = JSONDecoder()
    return data.split(separator: 10).compactMap { try? dec.decode(T.self, from: Data($0)) }
}

struct Window { var start, reset: Double }

/// 5시간 구간: 공식 초기화 시각 이후에는 첫 사용 시각을 10분 단위로 내려 새 구간의 시작으로 본다.
func fiveHourWindow(_ entries: [Entry], lastReset: Double?, now: Double) -> Window? {
    if let r = lastReset, r > now { return Window(start: r - fiveHours, reset: r) }
    var reset = lastReset ?? 0
    var w: Window?
    for e in entries where e.t >= reset && e.t <= now {
        let start = max((e.t / 600).rounded(.down) * 600, reset)
        reset = start + fiveHours
        w = Window(start: start, reset: reset)
    }
    guard let w, w.reset > now else { return nil }
    return w
}

func makeLimit(_ entries: [Entry], window: Window?, now: Double, length: Double, staleAfter: Double,
               history: [(t: Double, percent: Double, reset: Double)]) -> Limit {
    var out = Limit()
    func cost(_ a: Double, _ b: Double) -> Double { entries.reduce(0) { $1.t >= a && $1.t <= b ? $0 + $1.cost : $0 } }

    // 배율(%/비용): 구간마다 사용률이 가장 높은 공식 값 하나씩, 최근 3개 구간의 중앙값.
    var best: [Double: (t: Double, percent: Double, reset: Double)] = [:]
    for h in history where h.percent >= 3 && h.percent > (best[h.reset]?.percent ?? 0) { best[h.reset] = h }
    let rates = best.values.sorted { $0.reset > $1.reset }.compactMap { h -> Double? in
        let c = cost(h.reset - length, h.t); return c > 0 ? h.percent / c : nil
    }.prefix(3).sorted()
    let rate = rates.isEmpty ? nil : rates[rates.count / 2]

    guard let window else {           // 초기화 뒤 아직 사용하지 않음
        out.percent = history.isEmpty ? nil : 0; out.estimated = true
        return out
    }
    out.reset = window.reset
    for e in entries where e.t >= window.start && e.t <= now { out.fresh += e.fresh; out.cached += e.cached }
    let anchor = history.last { abs($0.reset - window.reset) < 120 }
    let added = cost(anchor.map { $0.t + 0.001 } ?? window.start, now)
    if let anchor { out.percent = min(100, anchor.percent + added * (rate ?? 0)) }
    else if let rate { out.percent = min(100, added * rate) }
    out.estimated = anchor == nil || added > 0
    if let last = history.last { out.stale = now - last.t > staleAfter } else { out.stale = true }
    return out
}

final class UsageReader {
    let root: URL
    private let claude: ClaudeLog
    init(root: URL, claudeDir: URL) { self.root = root; claude = ClaudeLog(claudeDir) }

    func snapshot(now: Double) -> Snapshot {
        var s = Snapshot(); s.now = now
        let data = root.appendingPathComponent("사용량")
        // 배율 계산에 쓸 지난 구간까지 포함해 4주 치를 읽는다.
        let entries = claude.read(since: now - 4 * oneWeek)
        let official = readLines(data.appendingPathComponent("클로드공식.jsonl"), Official.self)
            .filter { $0.t <= now && $0.t > now - 3 * oneWeek }.sorted { $0.t < $1.t }
        s.officialAt = official.last?.t
        s.five = makeLimit(entries, window: fiveHourWindow(entries, lastReset: official.last?.fiveReset, now: now),
                           now: now, length: fiveHours, staleAfter: 6 * 3600,
                           history: official.map { ($0.t, $0.five, $0.fiveReset) })
        var weekWindow: Window?
        if var r = official.last?.weekReset {
            while r <= now { r += oneWeek }
            weekWindow = Window(start: r - oneWeek, reset: r)
        }
        s.week = makeLimit(entries, window: weekWindow, now: now, length: oneWeek, staleAfter: 48 * 3600,
                           history: official.map { ($0.t, $0.week, $0.weekReset) })

        var pacific = Calendar(identifier: .gregorian); pacific.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        let date = Date(timeIntervalSince1970: now)
        let today = Calendar.current.startOfDay(for: date).timeIntervalSince1970
        let geminiDay = pacific.startOfDay(for: date)
        s.geminiReset = pacific.date(byAdding: .day, value: 1, to: geminiDay)!.timeIntervalSince1970
        for r in readLines(data.appendingPathComponent("직원.jsonl"), WorkerRow.self) where r.t <= now {
            if r.worker == "codex", r.t >= today { s.codexToday += r.fresh; s.codexCached += r.cached }
            if r.worker == "gemini" {
                if r.t >= geminiDay.timeIntervalSince1970 { s.geminiToday += r.fresh }
                if r.t >= now - oneWeek { s.geminiWeek += r.fresh }
            }
        }
        return s
    }
}

/// 코덱스 공식 프로그램에 사용률을 묻는다. 로그인 정보는 코덱스가 직접 다룬다.
func readCodexLimits() -> [CodexLimit]? {
    let p = Process(), input = Pipe(), output = Pipe()
    p.executableURL = URL(fileURLWithPath: "/Applications/ChatGPT.app/Contents/Resources/codex-cli/bin/codex")
    p.arguments = ["app-server"]
    p.standardInput = input; p.standardOutput = output; p.standardError = FileHandle.nullDevice
    guard (try? p.run()) != nil else { return nil }
    let killer = DispatchWorkItem { if p.isRunning { kill(p.processIdentifier, SIGKILL) } }
    DispatchQueue.global().asyncAfter(deadline: .now() + 25, execute: killer)
    defer { killer.cancel(); if p.isRunning { p.terminate() } }
    func send(_ s: String) { try? input.fileHandleForWriting.write(contentsOf: Data((s + "\n").utf8)) }
    send(#"{"id":1,"method":"initialize","params":{"clientInfo":{"name":"usage-menubar","version":"1.0"}}}"#)
    var buffer = Data()
    while true {
        let chunk = output.fileHandleForReading.availableData
        if chunk.isEmpty { return nil }
        buffer.append(chunk)
        while let i = buffer.firstIndex(of: 10) {
            let line = Data(buffer[buffer.startIndex..<i]); buffer = Data(buffer[(i + 1)...])
            guard let d = try? JSONSerialization.jsonObject(with: line) as? [String: Any], let id = d["id"] as? Int else { continue }
            if id == 1 {
                send(#"{"method":"initialized"}"#); send(#"{"id":2,"method":"account/rateLimits/read"}"#)
            } else if id == 2 {
                guard let r = (d["result"] as? [String: Any])?["rateLimits"] as? [String: Any] else { return nil }
                return ["primary", "secondary"].compactMap { k in
                    guard let w = r[k] as? [String: Any], let used = w["usedPercent"] as? NSNumber,
                          let mins = w["windowDurationMins"] as? NSNumber, let reset = w["resetsAt"] as? NSNumber else { return nil }
                    return CodexLimit(percent: used.doubleValue, minutes: mins.doubleValue, reset: reset.doubleValue)
                }
            }
        }
    }
}

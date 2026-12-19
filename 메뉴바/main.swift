import AppKit
import ServiceManagement
import SwiftUI
import UserNotifications

// MARK: 표시 형식

func tokens(_ n: Double) -> String {
    if n >= 999_500 { return String(format: "%.1fM", n / 1e6) }
    if n >= 1000 { return String(format: "%.0fK", n / 1e3) }
    return String(format: "%.0f", n)
}
func clock(_ t: Double, _ format: String) -> String {
    let f = DateFormatter(); f.locale = Locale(identifier: "ko_KR"); f.dateFormat = format
    return f.string(from: Date(timeIntervalSince1970: t))
}
func ago(_ t: Double, _ now: Double) -> String {
    let m = Int(max(0, now - t) / 60)
    return m < 1 ? "방금" : m < 60 ? "\(m)분 전" : m < 1440 ? "\(m / 60)시간 전" : "\(m / 1440)일 전"
}
func percentText(_ l: Limit) -> String {
    guard let p = l.percent else { return "–" }
    return (l.estimated && p > 0 ? "약 " : "") + "\(Int(p.rounded()))%"
}

// MARK: 상태

final class Model: ObservableObject {
    @Published var s = Snapshot()
    @Published var busy = false
    @Published var showPercent = UserDefaults.standard.object(forKey: "showPercent") as? Bool ?? true {
        didSet { UserDefaults.standard.set(showPercent, forKey: "showPercent") }
    }
    @Published var showCodex = UserDefaults.standard.object(forKey: "showCodex") as? Bool ?? true {
        didSet { UserDefaults.standard.set(showCodex, forKey: "showCodex") }
    }
    @Published var alerts = UserDefaults.standard.object(forKey: "alerts") as? Bool ?? true {
        didSet { UserDefaults.standard.set(alerts, forKey: "alerts") }
    }
    @Published var autoStart = SMAppService.mainApp.status == .enabled
    @Published var message: String?

    private let reader: UsageReader
    private let work = DispatchQueue(label: "usage"), codexWork = DispatchQueue(label: "codex")
    private var timers: [Timer] = []
    private var limits: [CodexLimit] = [], limitsAt: Double?
    init(_ reader: UsageReader) { self.reader = reader }

    func start() {
        refresh(codex: true)
        timers = [Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in self?.refresh(codex: false) },
                  Timer.scheduledTimer(withTimeInterval: 900, repeats: true) { [weak self] _ in self?.refresh(codex: true) }]
    }

    func refresh(codex: Bool) {
        work.async { [self] in
            let new = reader.snapshot(now: Date().timeIntervalSince1970)
            DispatchQueue.main.async { self.apply(new) }
        }
        guard codex, !busy else { return }
        busy = true
        codexWork.async { [self] in
            let found = readCodexLimits()
            DispatchQueue.main.async {
                self.busy = false
                if let found { self.limits = found; self.limitsAt = Date().timeIntervalSince1970 }
                self.apply(self.s)
            }
        }
    }

    private func apply(_ new: Snapshot) {
        var n = new
        n.codexLimits = limits.filter { $0.reset > Date().timeIntervalSince1970 }; n.codexLimitsAt = limitsAt
        s = n
        guard alerts else { return }
        if !n.five.stale { alert("클로드 5시간", n.five.percent, n.five.reset) }
        if !n.week.stale { alert("클로드 주간", n.week.percent, n.week.reset) }
        for l in n.codexLimits { alert("코덱스 " + windowName(l.minutes), l.percent, l.reset) }
    }

    /// 초기화 기간마다 80%, 95%에서 한 번씩만 알린다.
    private func alert(_ name: String, _ percent: Double?, _ reset: Double?) {
        guard let percent, let reset, let level = [95.0, 80].first(where: { percent >= $0 }) else { return }
        let key = "alert." + name, d = UserDefaults.standard
        let old = d.array(forKey: key) as? [Double] ?? [0, 0]
        if abs(old[0] - reset) < 120, old[1] >= level { return }
        d.set([reset, level], forKey: key)
        let c = UNMutableNotificationContent()
        c.title = "\(name) 한도 \(Int(level))% 도달"
        c.body = "현재 약 \(Int(percent.rounded()))%예요. \(clock(reset, "M월 d일 HH:mm"))에 초기화돼요."
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: key, content: c, trigger: nil))
    }

    func setAutoStart(_ on: Bool) {
        do { if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }; message = nil }
        catch { message = "자동 실행 설정 실패: 시스템 설정 > 로그인 항목을 확인해 주세요." }
        autoStart = SMAppService.mainApp.status == .enabled
    }
}

func windowName(_ minutes: Double) -> String {
    minutes >= 1440 ? (minutes == 10080 ? "주간" : "\(Int(minutes / 1440))일") : "\(Int(minutes / 60))시간"
}

// MARK: 화면

func adaptive(_ light: UInt32, _ dark: UInt32) -> Color {
    func c(_ h: UInt32) -> NSColor {
        NSColor(srgbRed: CGFloat(h >> 16 & 255) / 255, green: CGFloat(h >> 8 & 255) / 255, blue: CGFloat(h & 255) / 255, alpha: 1)
    }
    return Color(nsColor: NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? c(dark) : c(light) })
}
let claudeColor = adaptive(0xC9603F, 0xE58A6B)
let codexColor = adaptive(0x12805F, 0x4CC29B)
let geminiColor = adaptive(0x3A66D6, 0x86A8FF)

func level(_ p: Double?, _ normal: Color) -> Color {
    guard let p else { return normal }
    return p >= 95 ? .red : p >= 80 ? .orange : normal
}
func remain(_ reset: Double, _ now: Double) -> String {
    let m = Int(max(0, reset - now) / 60)
    if m >= 1440 { return "\(m / 1440)일 \(m % 1440 / 60)시간 뒤 초기화" }
    return m >= 60 ? "\(m / 60)시간 \(m % 60)분 뒤 초기화" : "\(m)분 뒤 초기화"
}

struct Bar: View {
    var percent: Double?; var color: Color; var height: CGFloat = 8
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(color.opacity(0.16))
                if let p = percent, p > 0 {
                    Capsule().fill(level(p, color).gradient)
                        .frame(width: max(height, g.size.width * min(p, 100) / 100))
                }
            }
        }
        .frame(height: height).padding(.vertical, 2)
        .accessibilityElement().accessibilityLabel("사용률")
        .accessibilityValue(percent.map { "\(Int($0.rounded()))퍼센트" } ?? "확인 불가")
    }
}

struct Percent: View {
    var limit: Limit; var size: CGFloat
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 2) {
            if limit.estimated, (limit.percent ?? 0) > 0 {
                Text("약").font(.system(size: max(10, size * 0.3), weight: .medium)).foregroundStyle(.secondary).padding(.trailing, 2)
            }
            Text(limit.percent.map { "\(Int($0.rounded()))" } ?? "–")
                .font(.system(size: size, weight: .semibold, design: .rounded)).monospacedDigit()
            if limit.percent != nil {
                Text("%").font(.system(size: size * 0.5, weight: .semibold, design: .rounded)).foregroundStyle(.secondary)
            }
        }
        .opacity(limit.stale ? 0.45 : 1)
    }
}

struct Name: View {
    var name: String; var symbol: String; var color: Color; var note: String
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).font(.system(size: 11, weight: .bold)).foregroundStyle(color)
                .frame(width: 24, height: 24)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(color.opacity(0.15)))
            Text(name).font(.system(size: 13, weight: .semibold))
            Spacer()
            Text(note).font(.system(size: 11)).foregroundStyle(.secondary)
        }
    }
}

struct Pair: View {
    var left: String; var right: String
    var body: some View {
        HStack { Text(left); Spacer(); Text(right) }
            .font(.system(size: 11)).monospacedDigit().foregroundStyle(.secondary)
    }
}

struct Stat: View {
    var title: String; var value: Double
    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title).font(.system(size: 11)).foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(tokens(value)).font(.system(size: 18, weight: .semibold, design: .rounded)).monospacedDigit()
                Text("토큰").font(.system(size: 11)).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

extension View {
    func card(_ tint: Color? = nil) -> some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        return padding(14).frame(maxWidth: .infinity, alignment: .leading)
            .background(shape.fill(Color(nsColor: .controlBackgroundColor).opacity(0.7)))
            .background(shape.fill((tint ?? .clear).opacity(0.10)))
            .overlay(shape.strokeBorder((tint ?? .primary).opacity(tint == nil ? 0.07 : 0.22)))
    }
}

struct Panel: View {
    @ObservedObject var m: Model
    var s: Snapshot { m.s }

    var claudeNote: String {
        guard let t = s.officialAt else { return "공식 확인 전" }
        return (s.five.stale ? "확인 필요 · " : "공식 확인 ") + ago(t, s.now)
    }

    var header: some View {
        HStack(spacing: 10) {
            Text("AI 사용량").font(.system(size: 15, weight: .bold))
            Spacer()
            Button { m.refresh(codex: true) } label: { Image(systemName: "arrow.clockwise") }
                .buttonStyle(.borderless).disabled(m.busy).help("새로고침").accessibilityLabel("새로고침")
            Menu {
                Picker("메뉴바 표시", selection: $m.showPercent) {
                    Text("클로드 사용률").tag(true); Text("클로드 토큰").tag(false)
                }
                Toggle("메뉴바에 코덱스 표시", isOn: $m.showCodex)
                Toggle("80%·95% 알림", isOn: $m.alerts)
                Toggle("맥 시작 시 자동 실행", isOn: Binding(get: { m.autoStart }, set: { m.setAutoStart($0) }))
                Divider()
                Button("종료") { NSApp.terminate(nil) }
            } label: { Image(systemName: "ellipsis.circle") }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().accessibilityLabel("설정")
        }
        .font(.system(size: 13)).foregroundStyle(.primary).padding(.horizontal, 4)
    }

    var claude: some View {
        VStack(alignment: .leading, spacing: 12) {
            Name(name: "클로드", symbol: "asterisk", color: claudeColor, note: claudeNote)
            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .lastTextBaseline) {
                    Percent(limit: s.five, size: 44)
                    Spacer()
                    VStack(alignment: .trailing, spacing: 2) {
                        Text("5시간 한도").font(.system(size: 12, weight: .medium))
                        Text(s.five.reset.map { remain($0, s.now) } ?? "사용 시작 전")
                            .font(.system(size: 11)).monospacedDigit().foregroundStyle(.secondary)
                    }
                }
                Bar(percent: s.five.percent, color: claudeColor, height: 12)
                Pair(left: "\(tokens(s.five.fresh)) 토큰 · 캐시 \(tokens(s.five.cached))",
                     right: s.five.reset.map { clock($0, "H:mm") } ?? "")
            }
            Divider()
            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .firstTextBaseline) {
                    Text("주간 한도").font(.system(size: 12, weight: .medium))
                    Spacer()
                    Percent(limit: s.week, size: 18)
                }
                Bar(percent: s.week.percent, color: claudeColor)
                Pair(left: "\(tokens(s.week.fresh)) 토큰 · 캐시 \(tokens(s.week.cached))",
                     right: s.week.reset.map { clock($0, "M/d(E) H:mm") } ?? "초기화 확인 불가")
            }
            Link(destination: URL(string: "https://claude.ai/settings/usage")!) {
                HStack(spacing: 3) { Text("공식 사용량 화면"); Image(systemName: "arrow.up.right").font(.system(size: 9, weight: .semibold)) }
            }
            .font(.system(size: 11, weight: .medium)).foregroundStyle(claudeColor)
        }
        .card(claudeColor)
    }

    var codex: some View {
        VStack(alignment: .leading, spacing: 10) {
            Name(name: "코덱스", symbol: "chevron.left.forwardslash.chevron.right", color: codexColor, note: "작업팀 호출만")
            if s.codexLimits.isEmpty {
                Stat(title: "오늘", value: s.codexToday)
                Pair(left: "한도", right: m.busy ? "확인 중…" : "확인 불가")
            }
            ForEach(Array(s.codexLimits.enumerated()), id: \.element.minutes) { i, l in
                VStack(spacing: 5) {
                    HStack(alignment: .bottom) {
                        if i == 0 { Stat(title: "오늘", value: s.codexToday) }
                        VStack(alignment: .leading, spacing: 1) {
                            Text("\(windowName(l.minutes)) 한도").font(.system(size: 11)).foregroundStyle(.secondary)
                            Percent(limit: Limit(percent: l.percent), size: 18)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    Bar(percent: l.percent, color: codexColor)
                    Pair(left: s.codexLimitsAt.map { "공식 확인 " + ago($0, s.now) } ?? "", right: clock(l.reset, "M/d(E) H:mm") + " 초기화")
                }
            }
        }
        .card()
    }

    var gemini: some View {
        VStack(alignment: .leading, spacing: 10) {
            Name(name: "제미나이", symbol: "sparkle", color: geminiColor, note: "작업팀 호출만")
            HStack { Stat(title: "오늘", value: s.geminiToday); Stat(title: "최근 7일", value: s.geminiWeek) }
            Pair(left: "한도 사용률 확인 불가", right: "매일 " + clock(s.geminiReset, "a h시") + " 초기화")
        }
        .card()
    }

    var body: some View {
        VStack(spacing: 10) {
            header
            claude
            codex
            gemini
            if let msg = m.message { Text(msg).font(.system(size: 11)).foregroundStyle(.red) }
        }
        .padding(14).frame(width: 320)
    }
}

struct Gauge { var symbol: String; var percent: Double?; var text: String }

/// 메뉴바 그림: AI마다 아이콘이 든 고리와 숫자. 평소에는 메뉴바 색을 따르고 80%부터 색으로 알린다.
func menuImage(_ gauges: [Gauge]) -> NSImage {
    let font = NSFont.monospacedDigitSystemFont(ofSize: 12.5, weight: .medium)
    let size: CGFloat = 18, gap: CGFloat = 4, between: CGFloat = 9
    let widths = gauges.map { ceil(($0.text as NSString).size(withAttributes: [.font: font]).width) }
    let total = widths.reduce(0) { $0 + $1 + size + gap } + between * CGFloat(max(0, gauges.count - 1))
    let warn = gauges.contains { ($0.percent ?? 0) >= 80 }
    let image = NSImage(size: NSSize(width: max(1, total), height: size), flipped: false) { _ in
        var x: CGFloat = 0
        for (g, width) in zip(gauges, widths) {
            let p = min(max(g.percent ?? 0, 0), 100)
            let base: NSColor = warn ? .labelColor : .black
            let color: NSColor = p >= 95 ? .systemRed : p >= 80 ? .systemOrange : base
            let c = NSPoint(x: x + size / 2, y: size / 2), radius: CGFloat = 7.75
            let track = NSBezierPath(); track.appendArc(withCenter: c, radius: radius, startAngle: 0, endAngle: 360)
            track.lineWidth = 2; color.withAlphaComponent(0.28).setStroke(); track.stroke()
            if p > 0 {
                let arc = NSBezierPath()
                arc.appendArc(withCenter: c, radius: radius, startAngle: 90, endAngle: 90 - 3.6 * p, clockwise: true)
                arc.lineWidth = 2; arc.lineCapStyle = .round; color.setStroke(); arc.stroke()
            }
            let config = NSImage.SymbolConfiguration(pointSize: 7, weight: .heavy).applying(.init(paletteColors: [color]))
            if let icon = NSImage(systemSymbolName: g.symbol, accessibilityDescription: nil)?.withSymbolConfiguration(config) {
                let k = min(1, 9 / max(icon.size.width, icon.size.height))
                let w = icon.size.width * k, h = icon.size.height * k
                icon.draw(in: NSRect(x: c.x - w / 2, y: c.y - h / 2, width: w, height: h))
            }
            let text = NSAttributedString(string: g.text, attributes: [.font: font, .foregroundColor: color])
            text.draw(at: NSPoint(x: x + size + gap, y: (size - text.size().height) / 2))
            x += size + gap + width + between
        }
        return true
    }
    image.isTemplate = !warn
    return image
}

// MARK: 메뉴바

final class AppDelegate: NSObject, NSApplicationDelegate {
    let model: Model
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    let popover = NSPopover()
    var watch: Any?
    init(_ m: Model) { model = m }

    func applicationDidFinishLaunching(_ n: Notification) {
        let host = NSHostingController(rootView: Panel(m: model)); host.sizingOptions = .preferredContentSize
        popover.contentViewController = host; popover.behavior = .transient
        item.button?.imagePosition = .imageOnly
        item.button?.target = self; item.button?.action = #selector(toggle)
        watch = model.objectWillChange.sink { [weak self] _ in DispatchQueue.main.async { self?.title() } }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
        if !UserDefaults.standard.bool(forKey: "launched") {
            UserDefaults.standard.set(true, forKey: "launched"); model.setAutoStart(true)
        }
        model.start(); title()
    }
    func title() {
        func percent(_ p: Double?) -> String { p.map { "\(Int($0.rounded()))%" } ?? "–" }
        let l = model.s.five
        var gauges = [Gauge(symbol: "asterisk", percent: l.percent, text: model.showPercent ? percent(l.percent) : tokens(l.fresh))]
        var tip = "클로드 5시간 " + percentText(l) + (l.stale ? " (확인 필요)" : "")
        if model.showCodex {
            // 한도가 여러 개면 가장 많이 찬 것을 보여 준다.
            let c = model.s.codexLimits.max { $0.percent < $1.percent }
            gauges.append(Gauge(symbol: "chevron.left.forwardslash.chevron.right", percent: c?.percent, text: percent(c?.percent)))
            tip += "\n코덱스 " + (c.map { "\(windowName($0.minutes)) \(percent($0.percent))" } ?? "확인 불가")
        }
        item.button?.image = menuImage(gauges)
        item.button?.toolTip = tip
        item.button?.setAccessibilityLabel(tip)
    }
    @objc func toggle() {
        guard let b = item.button else { return }
        if popover.isShown { popover.performClose(nil); return }
        model.refresh(codex: false)
        NSApp.activate(ignoringOtherApps: true)
        popover.show(relativeTo: b.bounds, of: b, preferredEdge: .minY)
    }
}

// MARK: 시작

signal(SIGPIPE, SIG_IGN)   // 코덱스가 먼저 꺼져도 앱은 계속 실행한다

let args = CommandLine.arguments
func arg(_ k: String) -> String? { args.firstIndex(of: k).flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil } }
// 앱은 "프로젝트 폴더/메뉴바/AI 사용량.app"에 있으므로 두 단계 위가 작업 폴더다.
let root = arg("--root").map { URL(fileURLWithPath: $0) } ?? Bundle.main.bundleURL.deletingLastPathComponent().deletingLastPathComponent()
let claudeDir = arg("--claude").map { URL(fileURLWithPath: $0) }
    ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/projects")
let reader = UsageReader(root: root, claudeDir: claudeDir)

if args.contains("--dump") {       // 시험용: 계산 결과만 출력
    var s = reader.snapshot(now: arg("--now").flatMap(Double.init) ?? Date().timeIntervalSince1970)
    if args.contains("--codex") { s.codexLimits = readCodexLimits() ?? [] }
    let e = JSONEncoder(); e.outputFormatting = [.prettyPrinted, .sortedKeys]
    print(String(data: try! e.encode(s), encoding: .utf8)!)
    exit(0)
}
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let model = Model(reader)
if let path = arg("--picture") {   // 시험용: 화면을 그림으로 저장
    var s = reader.snapshot(now: Date().timeIntervalSince1970)
    s.codexLimits = readCodexLimits() ?? []; s.codexLimitsAt = s.now; model.s = s
    let v = NSHostingView(rootView: Panel(m: model).background(Color(nsColor: .windowBackgroundColor)))
    let w = NSWindow(contentRect: NSRect(origin: .zero, size: v.fittingSize), styleMask: .borderless, backing: .buffered, defer: false)
    w.appearance = NSAppearance(named: args.contains("--dark") ? .darkAqua : .aqua)
    w.contentView = v; v.layoutSubtreeIfNeeded()
    RunLoop.main.run(until: Date().addingTimeInterval(0.5))
    let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds)!
    v.cacheDisplay(in: v.bounds, to: rep)
    for (i, p) in [23.0, 84].enumerated() {   // 메뉴바 그림도 4배 크기로 저장
        let icon = menuImage([Gauge(symbol: "asterisk", percent: p, text: "\(Int(p))%"),
                              Gauge(symbol: "chevron.left.forwardslash.chevron.right", percent: 7, text: "7%")])
        let big = NSImage(size: NSSize(width: icon.size.width * 4, height: icon.size.height * 4), flipped: false) { r in
            NSColor.white.setFill(); r.fill(); icon.draw(in: r); return true
        }
        try? big.tiffRepresentation?.write(to: URL(fileURLWithPath: path + ".menu\(i).tiff"))
    }
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
    exit(0)
}
let delegate = AppDelegate(model)
app.delegate = delegate
app.run()

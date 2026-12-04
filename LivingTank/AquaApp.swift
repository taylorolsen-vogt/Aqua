import MetalKit
import SwiftUI

@main
struct AquaApp: App {
    var body: some Scene {
        WindowGroup {
            TankScreen()
                .ignoresSafeArea()
                .statusBarHidden()
                .persistentSystemOverlays(.hidden)
        }
    }
}

struct TankScreen: View {
    /// "12 minutes", "1 hour".
    static func span(_ seconds: Float) -> String {
        let minutes = Int((seconds / 60).rounded())
        if minutes >= 60 { return minutes >= 120 ? "\(minutes / 60) hours" : "hour" }
        return minutes <= 1 ? "minute" : "\(minutes) minutes"
    }

    @State private var stats = TankStats()
    /// 0 = full readout, 1 = one calm line, 2 = nothing; triple-tap steps through them.
    @State private var statsMode = 1
    @State private var handle = TankHandle()
    @State private var treeData: (FamilyTree, Float)?
    @State private var showTree = false
    /// The swimmer the line at the bottom is about (followed, or just died), so tapping it opens the tree there.
    @State private var lineAbout: Int?
    @State private var treeFocus: Int?
    @State private var showJournal = false
    @State private var sharedPicture: SharedPicture?
    @State private var away: AwaySummary?
    @State private var sharedCode: SharedCode?
    @State private var askCode = false
    /// Show where swimmers have been in the last while, as faint trails.
    @State private var showTrails = ProcessInfo.processInfo.arguments.contains("-trailsOn")
    /// Show the water as the swimmers feel it (warmth, scent, current).
    @State private var showSenses = ProcessInfo.processInfo.arguments.contains("-sensesOn")
    @AppStorage(TankHaptics.settingKey) private var hapticsOn = true
    /// How far back the trails reach, in seconds of tank time (1 to 60 minutes).
    @State private var trailWindow: Double = 600
    @State private var pastedCode = ""
    @State private var codeRefused = false
    /// What the held swimmer said about itself, shown for a few seconds.
    @State private var inspected: String?
    /// How long the line at the bottom stays: longer for how a followed swimmer died.
    @State private var inspectedFor: Double = 6
    /// Catching up on time away: how far along, and over how long.
    @State private var catchingUp: (fraction: Float, seconds: Float)?
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        ZStack(alignment: .topLeading) {
            TankView(stats: $stats, handle: handle)
            if showTrails {
                TimelineView(.periodic(from: .now, by: 0.5)) { _ in
                    Canvas { ctx, size in
                        guard let tank = handle.tank, tank.width > 0, let eco = tank.ecosystem else { return }
                        let sx = size.width / CGFloat(tank.width), sy = size.height / CGFloat(tank.height)
                        let window = Float(trailWindow)
                        for id in tank.trails.swimmers(now: eco.time, seconds: window) {
                            let pts = tank.trails.path(of: id, now: eco.time, seconds: window)
                            guard pts.count > 1 else { continue }
                            var line = Path()
                            for (i, p) in pts.enumerated() {
                                let q = CGPoint(x: CGFloat(p.x) * sx, y: CGFloat(p.y) * sy)
                                if i == 0 { line.move(to: q) } else { line.addLine(to: q) }
                            }
                            let hunter = (eco.lives.first { $0.id == id }?.genome.hunter ?? 0) >= eco.settings.huntAt
                            ctx.stroke(line, with: .color(hunter ? .red.opacity(0.35) : .white.opacity(0.22)),
                                       style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
                        }
                    }
                }
                .allowsHitTesting(false)
                VStack(spacing: 2) {
                    Spacer()
                    Text("last \(Int(trailWindow / 60)) min")
                        .font(.system(size: 11, weight: .medium, design: .rounded))
                        .foregroundStyle(.white.opacity(0.6))
                    Slider(value: $trailWindow, in: 60...3600, step: 60)
                        .tint(.white.opacity(0.6)).padding(.horizontal, 40)
                        .accessibilityLabel("How far back to show trails")
                }
                .padding(.bottom, 24)
            }
            // A soft ring on the swimmer you held, until it dies; then a line says how it ended.
            TimelineView(.animation(minimumInterval: 1.0 / 30)) { _ in
                Canvas { ctx, size in
                    guard let tank = handle.tank, tank.width > 0, let eco = tank.ecosystem, let id = tank.followed else { return }
                    guard let life = eco.lives.first(where: { $0.id == id }) else {
                        let fate = eco.fate(of: id)
                        DispatchQueue.main.async {
                            guard tank.followed == id else { return }
                            tank.followed = nil
                            if let fate { inspectedFor = 15; inspected = fate; lineAbout = id }
                        }
                        return
                    }
                    let sx = size.width / CGFloat(tank.width), sy = size.height / CGFloat(tank.height)
                    let mid = life.creature.body.centre
                    let c = CGPoint(x: CGFloat(mid.x) * sx, y: CGFloat(mid.y) * sy)
                    let r: CGFloat = 34
                    ctx.stroke(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)),
                               with: .color(.white.opacity(0.35)), lineWidth: 1.2)
                }
            }
            .allowsHitTesting(false)
            Button { openTree(focus: nil) } label: {
                Image(systemName: "list.bullet.indent").font(.system(size: 16))
                    .foregroundStyle(.white.opacity(0.4)).padding(14)
            }
            .accessibilityLabel("Family tree")
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
            .padding(.top, 44).padding(.trailing, 6)
            Button {
                if let v = handle.tank?.hostView, let img = handle.tank?.wholeTankPicture(view: v) { sharedPicture = SharedPicture(image: img) }
            } label: {
                Image(systemName: "square.and.arrow.up").font(.system(size: 16))
                    .foregroundStyle(.white.opacity(0.4)).padding(14)
            }
            .accessibilityLabel("Share a picture of the tank")
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
            .padding(.top, 44 + 44).padding(.trailing, 6)
            Button { showTrails.toggle() } label: {
                Image(systemName: "point.topleft.down.to.point.bottomright.curvepath").font(.system(size: 16))
                    .foregroundStyle(.white.opacity(showTrails ? 0.85 : 0.4)).padding(14)
            }
            .accessibilityLabel("Show where swimmers have been")
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
            .padding(.top, 44 + 132).padding(.trailing, 6)
            Button { showSenses.toggle(); handle.tank?.showSenses = showSenses } label: {
                Image(systemName: "eye").font(.system(size: 16))
                    .foregroundStyle(.white.opacity(showSenses ? 0.85 : 0.4)).padding(14)
            }
            .accessibilityLabel("Show what the swimmers feel")
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
            .padding(.top, 44 + 220).padding(.trailing, 6)
            if showSenses {
                HStack(spacing: 12) {
                    Label("warmth", systemImage: "circle.fill").foregroundStyle(Color(red: 1, green: 0.55, blue: 0.2))
                    Label("food scent", systemImage: "circle.fill").foregroundStyle(Color(red: 0.4, green: 0.95, blue: 0.45))
                    Label("current", systemImage: "circle.fill").foregroundStyle(Color(red: 0.75, green: 0.88, blue: 1))
                }
                .labelStyle(SenseKey())
                .font(.system(size: 11, weight: .medium, design: .rounded))
                .padding(.horizontal, 12).padding(.vertical, 6)
                .background(.black.opacity(0.35), in: Capsule())
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                .padding(.bottom, 96)
                .allowsHitTesting(false)
            }
            // What the followed swimmer feels right now, read from its senses a few times a second.
            if showSenses {
                TimelineView(.periodic(from: .now, by: 0.2)) { _ in
                    if let tank = handle.tank, let eco = tank.ecosystem, let id = tank.followed,
                       let life = eco.lives.first(where: { $0.id == id }) {
                        FeltPanel(id: id, readings: life.creature.senses.readings(feelingOthers: eco.settings.feelOthers),
                                  thoughts: life.creature.brain.hidden,
                                  muscles: life.creature.body.command.readings)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .padding(.top, 44 + 56).padding(.leading, 12)
                .allowsHitTesting(false)
            }
            Button { showJournal = true } label: {
                Image(systemName: "book").font(.system(size: 16))
                    .foregroundStyle(.white.opacity(0.4)).padding(14)
            }
            .accessibilityLabel("Claude's journal")
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
            .padding(.top, 44 + 176).padding(.trailing, 6)
            Menu {
                Button("Send this tank as a code", systemImage: "paperplane") {
                    if let c = handle.tank?.seedCode() { sharedCode = SharedCode(text: c) }
                }
                Button("Start a new tank from a code", systemImage: "square.and.arrow.down") {
                    pastedCode = UIPasteboard.general.string ?? ""; askCode = true
                }
                Toggle("Feel bites and births", systemImage: "waveform", isOn: $hapticsOn)
            } label: {
                Image(systemName: "paperplane").font(.system(size: 16))
                    .foregroundStyle(.white.opacity(0.4)).padding(14)
            }
            .accessibilityLabel("Send a tank or start from one")
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
            .padding(.top, 44 + 88).padding(.trailing, 6)
            if statsMode == 1 {
                Text(stats.grid.isEmpty ? "" : stats.visitorJustArrived ? "A hunter has swum in · \(stats.population) alive" : stats.hunterJustBorn ? "A swimmer was born a hunter · \(stats.population) alive" : stats.biteJustHappened ? "A hunter just ate a swimmer · \(stats.population) alive" : "\(stats.population) alive · generation \(stats.generation)\(stats.hunters > 0 ? " · \(stats.hunters) hunter\(stats.hunters == 1 ? "" : "s")" : "")\(stats.eaten > 0 ? " · \(stats.eaten) eaten" : "") · \(stats.dayPhase.isEmpty ? "steady light" : stats.dayPhase)")
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    .foregroundStyle(.white.opacity(0.5))
                    .padding(.top, 58).padding(.leading, 18)
                    .allowsHitTesting(false)
            }
            if statsMode == 0 {
                Text(stats.grid.isEmpty ? "Aqua" : String(format: "Aqua · %.1f ms GPU · %.0f fps · %@\n%d alive · %d algae · generation %d\n%d born · %d died · %.0f%% of nutrient dissolved\n%d hunters · %d eaten · %@", stats.gpuMilliseconds, stats.framesPerSecond, stats.grid, stats.population, stats.food, stats.generation, stats.births, stats.deaths, stats.dissolved * 100, stats.hunters, stats.eaten, stats.dayPhase.isEmpty ? "steady light" : "\(stats.dayPhase) \(Int(stats.sun * 100))%"))
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.45))
                    .padding(.top, 58)
                    .padding(.leading, 18)
                    .allowsHitTesting(false)
            }
        }
        .background(Color.black)
        .overlay {
            if let catchingUp {
                VStack(spacing: 10) {
                    Text("Catching up on the \(Self.span(catchingUp.seconds)) you were away…")
                        .font(.system(size: 15, weight: .medium, design: .rounded))
                    ProgressView(value: Double(catchingUp.fraction)).tint(.white.opacity(0.8)).frame(width: 200)
                    Text("The tank keeps living while the app is closed. It comes back as soon as this finishes.")
                        .font(.system(size: 12, design: .rounded)).foregroundStyle(.white.opacity(0.6))
                        .multilineTextAlignment(.center).frame(width: 240)
                }
                .foregroundStyle(.white.opacity(0.9))
                .padding(20)
                .background(.black.opacity(0.5), in: RoundedRectangle(cornerRadius: 18))
                .allowsHitTesting(false)
            }
        }
        .overlay(alignment: .bottom) {
            if let inspected, away == nil {
                VStack(spacing: 3) {
                    Text(inspected)
                        .font(.system(size: 13, weight: .medium, design: .rounded))
                        .foregroundStyle(.white.opacity(0.85))
                    if lineAbout != nil {
                        Text("Tap for its family")
                            .font(.system(size: 11, design: .rounded))
                            .foregroundStyle(.white.opacity(0.5))
                    }
                }
                    .padding(12)
                    .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 14))
                    .padding(.bottom, 50)
                    .allowsHitTesting(lineAbout != nil)
                    .onTapGesture { openTree(focus: lineAbout) }
                    .task(id: inspected) { if ProcessInfo.processInfo.arguments.contains("-inspectSoon") { return }; try? await Task.sleep(for: .seconds(inspectedFor)); self.inspected = nil; inspectedFor = 6 }
            }
            if let away {
                Text(([ "While you were away", away.text ] + away.highlights).joined(separator: "\n"))
                    .font(.system(size: 13, design: .rounded))
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.white.opacity(0.85))
                    .padding(14)
                    .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 14))
                    .padding(.horizontal, 24).padding(.bottom, 50)
                    .onTapGesture { self.away = nil }
                    .task { try? await Task.sleep(for: .seconds(15)); self.away = nil }
            }
        }
        .sheet(item: $sharedPicture) { ShareSheet(image: $0.image) }
        .sheet(item: $sharedCode) { ShareSheet(items: [$0.text]) }
        .sheet(isPresented: $showJournal) { JournalView() }
        .alert("Start a new tank from a code?", isPresented: $askCode) {
            TextField("aqua-tank:2:…", text: $pastedCode)
            Button("Replace my tank", role: .destructive) {
                if handle.tank?.startFromCode(pastedCode) != true { codeRefused = true }
            }
            Button("Add beside mine") {
                let n = handle.tank?.addGuests(fromCode: pastedCode) ?? 0
                if n == 0 { codeRefused = true }
                else { inspected = n == 1 ? "1 guest arrived" : "\(n) guests arrived" }
            }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Replacing swaps your swimmers for the ones in the code; adding keeps yours and lets the new ones join.") }
        .alert("Couldn't use that code", isPresented: $codeRefused) { Button("OK") {} }
        .fullScreenCover(isPresented: $showTree) {
            if let (tree, time) = treeData { FamilyTreeView(tree: tree, time: time, focus: treeFocus, lineMap: handle.tank?.ecosystem?.lineMap ?? LineMap()) }
        }
        .onTapGesture(count: 3) { statsMode = (statsMode + 1) % 3 }
        .onAppear {
            handle.tank?.onAway = { away = $0 }
            handle.tank?.onInspect = { inspectedFor = 6; inspected = $0; lineAbout = handle.tank?.followed }
            handle.tank?.onCatchUp = { fraction, seconds in
                catchingUp = fraction.map { ($0, seconds) }
            }
            // `-tree`: open the family tree after 40 s, for checking it without tapping.
            if ProcessInfo.processInfo.arguments.contains("-tree") {
                DispatchQueue.main.asyncAfter(deadline: .now() + 40) {
                    openTree(focus: nil)
                }
            }
            // `-treeSoon` / `-askCode`: open the tree or the "start from a code" box after 8 s, so a
            // screenshot can catch them without tapping.
            if ProcessInfo.processInfo.arguments.contains("-treeSoon") {
                DispatchQueue.main.asyncAfter(deadline: .now() + 8) {
                    openTree(focus: nil)
                }
            }
            // `-familySoon` (with `-inspectSoon`): open the tree on the followed swimmer after 14 s.
            if ProcessInfo.processInfo.arguments.contains("-familySoon") {
                DispatchQueue.main.asyncAfter(deadline: .now() + 14) { openTree(focus: handle.tank?.followed) }
            }
            if ProcessInfo.processInfo.arguments.contains("-askCode") {
                DispatchQueue.main.asyncAfter(deadline: .now() + 8) {
                    pastedCode = handle.tank?.seedCode() ?? ""; askCode = true
                }
            }
            // `-awake`: keep the screen on, for measuring runs on the phone (otherwise auto-lock
            // pauses the tank after a minute or so and the log goes quiet).
            if ProcessInfo.processInfo.arguments.contains("-awake") {
                UIApplication.shared.isIdleTimerDisabled = true
                print("[Aqua] keeping the screen awake")
            }
        }
        .onChange(of: inspected) { _, now in if now == nil { lineAbout = nil } }
        .onChange(of: scenePhase) { _, phase in
            // So a log that stops is explained: the tank only runs while it's on screen.
            switch phase {
            case .active: print("[Aqua] app active")
            case .inactive:
                if let v = handle.tank?.hostView { handle.tank?.saveWidgetPictures(view: v) }
                print("[Aqua] app inactive")
            case .background:
                handle.tank?.saveNow()
                print("[Aqua] app in the background (tank paused)")
            @unknown default: break
            }
        }
    }
}

/// The MTKView that shows the tank and turns touches into stirring.
struct TankView: UIViewRepresentable {
    @Binding var stats: TankStats
    let handle: TankHandle

    func makeUIView(context: Context) -> TouchTankView {
        let view = TouchTankView(frame: .zero, device: nil)
        context.coordinator.tank = Tank(view: view)
        context.coordinator.tank?.onStats = { stats = $0 }
        view.tank = context.coordinator.tank
        handle.tank = context.coordinator.tank
        view.isMultipleTouchEnabled = true
        return view
    }

    func updateUIView(_ uiView: TouchTankView, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator {
        var tank: Tank?
    }
}

final class TouchTankView: MTKView {
    weak var tank: Tank?
    private var lastPoint: [ObjectIdentifier: (CGPoint, TimeInterval)] = [:]
    /// Where and when each touch began, to tell a tap (drop food) from a stir.
    private var firstPoint: [ObjectIdentifier: (CGPoint, TimeInterval)] = [:]
    private var hue: Float = .random(in: 0..<1)

    private var holdTimer: Timer?

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        hue += 0.13
        holdTimer?.invalidate()
        if touches.count == 1, let t = touches.first {
            let id = ObjectIdentifier(t), start = t.location(in: self)
            // Held still for half a second: ask the swimmer there who it is.
            holdTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: false) { [weak self] _ in
                guard let self, let now = self.lastPoint[id]?.0,
                      hypot(now.x - start.x, now.y - start.y) < 10 else { return }
                self.firstPoint[id] = nil   // so letting go isn't also a tap that drops food
                self.tank?.inspect(at: start, in: self.bounds.size)
            }
        }
        for touch in touches {
            lastPoint[ObjectIdentifier(touch)] = (touch.location(in: self), touch.timestamp)
            firstPoint[ObjectIdentifier(touch)] = (touch.location(in: self), touch.timestamp)
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches {
            let id = ObjectIdentifier(touch)
            let point = touch.location(in: self)
            guard let (last, then) = lastPoint[id] else { continue }
            let dt = max(touch.timestamp - then, 1.0 / 120.0)
            let velocity = CGVector(dx: (point.x - last.x) / dt, dy: (point.y - last.y) / dt)
            tank?.stir(at: point, velocity: velocity, in: bounds.size, color: Tank.color(hue: hue))
            lastPoint[id] = (point, touch.timestamp)
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches {
            let id = ObjectIdentifier(touch)
            if let (start, then) = firstPoint[id] {
                let p = touch.location(in: self)
                if hypot(p.x - start.x, p.y - start.y) < 10, touch.timestamp - then < 0.3 {
                    tank?.dropFood(at: p, in: bounds.size)
                }
            }
            lastPoint[id] = nil
            firstPoint[id] = nil
        }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches {
            lastPoint[ObjectIdentifier(touch)] = nil
            firstPoint[ObjectIdentifier(touch)] = nil
        }
    }
}

extension TankScreen {
    /// Opens the family tree; with `focus`, on that swimmer, picked and scrolled into view.
    func openTree(focus: Int?) {
        guard let s = handle.snapshot() else { return }
        treeFocus = focus
        treeData = (FamilyTree(record: s.record), s.time)
        showTree = true
    }
}

struct SharedPicture: Identifiable { let id = UUID(); let image: UIImage }

struct SharedCode: Identifiable { let id = UUID(); let text: String }

struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    init(image: UIImage) { items = [image] }
    init(items: [Any]) { self.items = items }
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ vc: UIActivityViewController, context: Context) {}
}


/// A small dot and a word, for the key under "what the swimmers feel".
private struct SenseKey: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) {
            configuration.icon.font(.system(size: 7))
            configuration.title.foregroundStyle(.white.opacity(0.75))
        }
    }
}

/// A small card listing what one swimmer feels: a bar per sense, in the colours the water uses.
private struct FeltPanel: View {
    let id: Int
    let readings: [Senses.Reading]
    /// The brain's hidden neurons, each −1…1.
    var thoughts: [Float] = []
    /// What the muscles are told: turn and beat.
    var muscles: [Senses.Reading] = []

    private func colour(_ name: String) -> Color {
        if name.hasPrefix("smell") { return Color(red: 0.4, green: 0.95, blue: 0.45) }
        if name == "warmth" { return Color(red: 1, green: 0.55, blue: 0.2) }
        if name == "current" { return Color(red: 0.75, green: 0.88, blue: 1) }
        if name == "light" { return Color(red: 1, green: 0.95, blue: 0.7) }
        if name == "turn" || name == "beat" { return Color(red: 1, green: 0.5, blue: 0.55) }
        return .white.opacity(0.6)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("#\(id.formatted()) feels").font(.system(size: 11, weight: .semibold, design: .rounded))
                .foregroundStyle(.white.opacity(0.8))
            ForEach(readings, id: \.name) { r in
                HStack(spacing: 6) {
                    Text(r.name).frame(width: 70, alignment: .leading)
                        .foregroundStyle(.white.opacity(0.65))
                    bar(r)
                }
            }
            if !thoughts.isEmpty {
                HStack(spacing: 6) {
                    Text("thinks").frame(width: 70, alignment: .leading)
                        .foregroundStyle(.white.opacity(0.65))
                    // One dot per neuron: bright when it fires hard, warm when positive, cool when negative.
                    HStack(spacing: 4) {
                        ForEach(thoughts.indices, id: \.self) { i in
                            let v = Double(max(-1, min(1, thoughts[i])))
                            Circle().fill(v >= 0 ? Color(red: 1, green: 0.85, blue: 0.6) : Color(red: 0.6, green: 0.75, blue: 1))
                                .opacity(0.15 + 0.85 * abs(v))
                                .frame(width: 7, height: 7)
                        }
                    }
                    .frame(width: 60, alignment: .leading)
                }
                .padding(.top, 2)
            }
            ForEach(muscles, id: \.name) { r in
                HStack(spacing: 6) {
                    Text(r.name).frame(width: 70, alignment: .leading)
                        .foregroundStyle(.white.opacity(0.8))
                    bar(r)
                }
            }
        }
        .font(.system(size: 10, weight: .medium, design: .rounded))
        .padding(8)
        .background(.black.opacity(0.35), in: RoundedRectangle(cornerRadius: 8))
    }

    /// A bar from the left; the current, which has a side, grows from the middle toward it.
    @ViewBuilder private func bar(_ r: Senses.Reading) -> some View {
        let w: CGFloat = 60
        ZStack(alignment: .leading) {
            Capsule().fill(.white.opacity(0.12)).frame(width: w, height: 4)
            if r.name == "current" || r.name == "turn" {
                let half = CGFloat(min(1, abs(r.level))) * w / 2
                Capsule().fill(colour(r.name)).frame(width: max(2, half), height: 4)
                    .offset(x: r.level < 0 ? w / 2 - half : w / 2)
            } else {
                Capsule().fill(colour(r.name)).frame(width: max(2, CGFloat(min(1, max(0, r.level))) * w), height: 4)
            }
        }
        .frame(width: w, alignment: .leading)
    }
}

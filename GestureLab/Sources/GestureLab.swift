// GestureLab - GestureHub가 보낸 터치와 제스처가 앱에 실제로 어떻게 들어오는지 보여 주는 검증용 iOS 앱.
//
// - 화면 전체가 터치 캔버스다. 손가락마다 번호가 붙은 원과 궤적을 그린다.
// - UIKit 제스처 인식기(탭, 롱프레스, 핀치, 회전, 팬, 스와이프, 엣지 팬)를 동시에 붙여서
//   어떤 제스처로 인식됐는지 화면과 로그 파일(Documents/gesturelab.jsonl)에 남긴다.
// - 로그 파일은 `xcrun simctl get_app_container <udid> dev.gesturehub.GestureLab data`로 꺼내
//   자동 검증에 쓸 수 있다.

import UIKit

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     configurationForConnecting connectingSceneSession: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        let config = UISceneConfiguration(name: "Default", sessionRole: connectingSceneSession.role)
        config.delegateClass = SceneDelegate.self
        return config
    }
}

final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
        guard let windowScene = scene as? UIWindowScene else { return }
        let window = UIWindow(windowScene: windowScene)
        window.rootViewController = LabViewController()
        window.makeKeyAndVisible()
        self.window = window
    }
}

// MARK: - Event log

final class EventLog {
    static let shared = EventLog()
    private let url: URL
    private let queue = DispatchQueue(label: "gesturelab.log")
    private(set) var lines: [String] = []
    var onChange: (() -> Void)?

    private init() {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        url = docs.appendingPathComponent("gesturelab.jsonl")
    }

    func record(_ kind: String, _ fields: [String: Any] = [:], display: String) {
        var payload = fields
        payload["kind"] = kind
        payload["t"] = Date().timeIntervalSince1970
        lines.insert(display, at: 0)
        if lines.count > 14 { lines.removeLast(lines.count - 14) }
        onChange?()
        guard let data = try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]) else { return }
        let url = self.url
        queue.async {
            var line = data
            line.append(0x0A)
            if let handle = try? FileHandle(forWritingTo: url) {
                handle.seekToEndOfFile()
                handle.write(line)
                try? handle.close()
            } else {
                try? line.write(to: url)
            }
        }
    }

    func clear() {
        lines.removeAll()
        onChange?()
        let url = self.url
        queue.async { try? FileManager.default.removeItem(at: url) }
    }
}

// MARK: - Touch canvas

final class TouchCanvasView: UIView {
    struct Track {
        var index: Int
        var points: [CGPoint]
        var color: UIColor
    }

    /// 손가락들이 중심에서 떨어진 평균 거리. 핀치에서 시작 대비 끝 비율로 벌어짐/오므림을 판정한다.
    private static func spread(_ points: [CGPoint]) -> CGFloat {
        guard points.count > 1 else { return 0 }
        let cx = points.map(\.x).reduce(0, +) / CGFloat(points.count)
        let cy = points.map(\.y).reduce(0, +) / CGFloat(points.count)
        return points.map { hypot($0.x - cx, $0.y - cy) }.reduce(0, +) / CGFloat(points.count)
    }

    private var tracks: [ObjectIdentifier: Track] = [:]
    private var finished: [Track] = []
    private var nextIndex = 1
    private(set) var maxSimultaneous = 0
    var onTouchesChanged: ((Int) -> Void)?

    private let palette: [UIColor] = [.systemRed, .systemBlue, .systemGreen, .systemOrange,
                                      .systemPurple, .systemPink, .systemTeal, .systemYellow,
                                      .systemIndigo, .systemBrown]

    override init(frame: CGRect) {
        super.init(frame: frame)
        isMultipleTouchEnabled = true
        backgroundColor = .systemBackground
        contentMode = .redraw
    }

    required init?(coder: NSCoder) { fatalError() }

    func reset() {
        tracks.removeAll()
        finished.removeAll()
        nextIndex = 1
        maxSimultaneous = 0
        setNeedsDisplay()
        onTouchesChanged?(0)
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        if tracks.isEmpty {
            finished.removeAll()
            nextIndex = 1
        }
        for touch in touches {
            let idx = nextIndex
            nextIndex += 1
            tracks[ObjectIdentifier(touch)] = Track(index: idx, points: [touch.location(in: self)],
                                                    color: palette[(idx - 1) % palette.count])
        }
        let active = event?.allTouches?.filter { $0.phase != .ended && $0.phase != .cancelled }.count ?? tracks.count
        maxSimultaneous = max(maxSimultaneous, active)
        let pts = touches.map { touch -> [String: Double] in
            let p = touch.location(in: self)
            return ["x": Double(p.x / bounds.width), "y": Double(p.y / bounds.height)]
        }
        EventLog.shared.record("touchesBegan", ["count": touches.count, "active": active, "points": pts],
                               display: "↓ touchesBegan +\(touches.count) (활성 \(active))")
        onTouchesChanged?(active)
        setNeedsDisplay()
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches {
            tracks[ObjectIdentifier(touch)]?.points.append(touch.location(in: self))
        }
        setNeedsDisplay()
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        finish(touches, cancelled: false)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        finish(touches, cancelled: true)
    }

    private func finish(_ touches: Set<UITouch>, cancelled: Bool) {
        for touch in touches {
            if let track = tracks.removeValue(forKey: ObjectIdentifier(touch)) {
                finished.append(track)
            }
        }
        let active = tracks.count
        if active == 0 {
            let starts = finished.compactMap(\.points.first)
            let ends = finished.compactMap(\.points.last)
            let s0 = Self.spread(starts)
            let s1 = Self.spread(ends)
            var fields: [String: Any] = ["max": maxSimultaneous, "fingers": finished.count]
            if s0 > 1 { fields["spread"] = Double(s1 / s0) }
            EventLog.shared.record(cancelled ? "touchesCancelled" : "touchesEnded", fields,
                                   display: "↑ 터치 종료 - 손가락 \(finished.count)개, 동시 최대 \(maxSimultaneous)" + (cancelled ? " (취소)" : ""))
            maxSimultaneous = 0
        }
        onTouchesChanged?(active)
        setNeedsDisplay()
    }

    override func draw(_ rect: CGRect) {
        guard let ctx = UIGraphicsGetCurrentContext() else { return }
        // 바둑판 눈금: 좌표 감을 잡기 쉽게 10% 간격으로 그린다.
        ctx.setStrokeColor(UIColor.separator.withAlphaComponent(0.35).cgColor)
        ctx.setLineWidth(0.5)
        for i in 1..<10 {
            let x = bounds.width * CGFloat(i) / 10
            let y = bounds.height * CGFloat(i) / 10
            ctx.move(to: CGPoint(x: x, y: 0)); ctx.addLine(to: CGPoint(x: x, y: bounds.height))
            ctx.move(to: CGPoint(x: 0, y: y)); ctx.addLine(to: CGPoint(x: bounds.width, y: y))
        }
        ctx.strokePath()

        for track in finished { drawTrack(track, in: ctx, active: false) }
        for track in tracks.values { drawTrack(track, in: ctx, active: true) }
    }

    private func drawTrack(_ track: Track, in ctx: CGContext, active: Bool) {
        let alpha: CGFloat = active ? 1 : 0.35
        ctx.setStrokeColor(track.color.withAlphaComponent(alpha).cgColor)
        ctx.setLineWidth(3)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        if let first = track.points.first {
            ctx.move(to: first)
            for p in track.points.dropFirst() { ctx.addLine(to: p) }
            ctx.strokePath()
        }
        guard let last = track.points.last else { return }
        let radius: CGFloat = active ? 30 : 14
        let circle = CGRect(x: last.x - radius, y: last.y - radius, width: radius * 2, height: radius * 2)
        ctx.setFillColor(track.color.withAlphaComponent(active ? 0.35 : 0.2).cgColor)
        ctx.fillEllipse(in: circle)
        ctx.setStrokeColor(track.color.withAlphaComponent(alpha).cgColor)
        ctx.strokeEllipse(in: circle)
        let label = "\(track.index)" as NSString
        let attrs: [NSAttributedString.Key: Any] = [
            .font: UIFont.monospacedDigitSystemFont(ofSize: active ? 22 : 13, weight: .bold),
            .foregroundColor: track.color.withAlphaComponent(alpha),
        ]
        let size = label.size(withAttributes: attrs)
        label.draw(at: CGPoint(x: last.x - size.width / 2, y: last.y - size.height / 2), withAttributes: attrs)
    }
}

// MARK: - View controller

final class LabViewController: UIViewController, UIGestureRecognizerDelegate {
    private let canvas = TouchCanvasView()
    private let statusLabel = UILabel()
    private let metricsLabel = UILabel()
    private let logLabel = UILabel()
    private var pinchScale: CGFloat = 1
    private var rotationDegrees: CGFloat = 0
    private var panInfo = "-"
    /// 키보드 시험용 입력창. 입력 내용·입력 언어·화면 키보드 표시를 기록한다.
    private let textField = UITextField()
    private var lastInputMode = ""

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground

        canvas.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(canvas)

        let header = UIStackView(arrangedSubviews: [statusLabel, metricsLabel])
        header.axis = .vertical
        header.spacing = 4
        header.isUserInteractionEnabled = false
        header.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(header)

        statusLabel.font = .systemFont(ofSize: 20, weight: .bold)
        metricsLabel.font = .monospacedSystemFont(ofSize: 13, weight: .regular)
        metricsLabel.numberOfLines = 0
        logLabel.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        logLabel.numberOfLines = 0
        logLabel.textColor = .secondaryLabel
        logLabel.isUserInteractionEnabled = false
        logLabel.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(logLabel)

        var clearConfig = UIButton.Configuration.bordered()
        clearConfig.title = "지우기"
        let clear = UIButton(configuration: clearConfig, primaryAction: UIAction { [weak self] _ in
            EventLog.shared.clear()
            self?.canvas.reset()
            self?.pinchScale = 1
            self?.rotationDegrees = 0
            self?.panInfo = "-"
            self?.refresh()
        })
        clear.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(clear)

        textField.placeholder = "키보드 시험 입력창"
        textField.borderStyle = .roundedRect
        textField.autocorrectionType = .no
        textField.autocapitalizationType = .none
        textField.spellCheckingType = .no
        textField.accessibilityIdentifier = "labText"
        textField.translatesAutoresizingMaskIntoConstraints = false
        textField.addAction(UIAction { [weak self] _ in self?.textChanged() }, for: .editingChanged)
        view.addSubview(textField)
        let center = NotificationCenter.default
        center.addObserver(forName: UITextInputMode.currentInputModeDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.recordInputMode()
        }
        center.addObserver(forName: UIResponder.keyboardDidShowNotification, object: nil, queue: .main) { note in
            let frame = (note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect) ?? .zero
            EventLog.shared.record("keyboardShown", ["height": Double(frame.height)], display: String(format: "⌨︎ 화면 키보드 보임 (%.0f)", frame.height))
        }
        center.addObserver(forName: UIResponder.keyboardDidHideNotification, object: nil, queue: .main) { _ in
            EventLog.shared.record("keyboardHidden", [:], display: "⌨︎ 화면 키보드 숨김")
        }

        let guide = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            canvas.topAnchor.constraint(equalTo: view.topAnchor),
            canvas.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            canvas.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            canvas.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            header.topAnchor.constraint(equalTo: guide.topAnchor, constant: 8),
            header.leadingAnchor.constraint(equalTo: guide.leadingAnchor, constant: 16),
            header.trailingAnchor.constraint(lessThanOrEqualTo: clear.leadingAnchor, constant: -8),
            clear.topAnchor.constraint(equalTo: guide.topAnchor, constant: 8),
            clear.trailingAnchor.constraint(equalTo: guide.trailingAnchor, constant: -16),
            textField.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 10),
            textField.leadingAnchor.constraint(equalTo: guide.leadingAnchor, constant: 16),
            textField.trailingAnchor.constraint(equalTo: guide.trailingAnchor, constant: -16),
            logLabel.leadingAnchor.constraint(equalTo: guide.leadingAnchor, constant: 16),
            logLabel.trailingAnchor.constraint(equalTo: guide.trailingAnchor, constant: -16),
            logLabel.bottomAnchor.constraint(equalTo: guide.bottomAnchor, constant: -8),
        ])

        canvas.onTouchesChanged = { [weak self] _ in self?.refresh() }
        EventLog.shared.onChange = { [weak self] in self?.refresh() }
        installRecognizers()
        refresh()
        EventLog.shared.record("launch", [:], display: "GestureLab 시작")
    }

    override var prefersHomeIndicatorAutoHidden: Bool { false }

    override var canBecomeFirstResponder: Bool { true }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if ProcessInfo.processInfo.arguments.contains("-focusText") {
            textField.becomeFirstResponder()
            recordInputMode()
        } else {
            becomeFirstResponder()
        }
    }

    private func textChanged() {
        let value = textField.text ?? ""
        EventLog.shared.record("text", ["value": value, "inputMode": textField.textInputMode?.primaryLanguage ?? ""],
                               display: "✎ 입력: \(value)")
    }

    private func recordInputMode() {
        let mode = textField.textInputMode?.primaryLanguage ?? "?"
        guard mode != lastInputMode else { return }
        lastInputMode = mode
        EventLog.shared.record("inputMode", ["language": mode], display: "🌐 입력 언어: \(mode)")
    }

    override func motionEnded(_ motion: UIEvent.EventSubtype, with event: UIEvent?) {
        if motion == .motionShake {
            EventLog.shared.record("shake", [:], display: "〰 흔들기 감지")
        }
    }

    override var preferredScreenEdgesDeferringSystemGestures: UIRectEdge { [.left, .right] }

    private func refresh() {
        statusLabel.text = "GestureLab"
        metricsLabel.text = String(format: "핀치 배율 %.2f · 회전 %.0f° · 팬 %@", pinchScale, rotationDegrees, panInfo)
        logLabel.text = EventLog.shared.lines.joined(separator: "\n")
    }

    // MARK: Recognizers

    private func add(_ recognizer: UIGestureRecognizer) {
        recognizer.delegate = self
        recognizer.cancelsTouchesInView = false
        recognizer.delaysTouchesEnded = false
        canvas.addGestureRecognizer(recognizer)
    }

    private func installRecognizers() {
        for fingers in 1...5 {
            let double = UITapGestureRecognizer(target: self, action: #selector(handleTap(_:)))
            double.numberOfTouchesRequired = fingers
            double.numberOfTapsRequired = 2
            add(double)

            let single = UITapGestureRecognizer(target: self, action: #selector(handleTap(_:)))
            single.numberOfTouchesRequired = fingers
            single.numberOfTapsRequired = 1
            single.require(toFail: double)
            add(single)

            let long = UILongPressGestureRecognizer(target: self, action: #selector(handleLongPress(_:)))
            long.numberOfTouchesRequired = fingers
            long.minimumPressDuration = 0.5
            add(long)

            for direction in [UISwipeGestureRecognizer.Direction.left, .right, .up, .down] {
                let swipe = UISwipeGestureRecognizer(target: self, action: #selector(handleSwipe(_:)))
                swipe.direction = direction
                swipe.numberOfTouchesRequired = fingers
                add(swipe)
            }
        }

        let triple = UITapGestureRecognizer(target: self, action: #selector(handleTap(_:)))
        triple.numberOfTapsRequired = 3
        add(triple)

        add(UIPinchGestureRecognizer(target: self, action: #selector(handlePinch(_:))))
        add(UIRotationGestureRecognizer(target: self, action: #selector(handleRotation(_:))))

        let pan = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
        pan.maximumNumberOfTouches = 10
        add(pan)

        let leftEdge = UIScreenEdgePanGestureRecognizer(target: self, action: #selector(handleEdge(_:)))
        leftEdge.edges = .left
        add(leftEdge)
        let rightEdge = UIScreenEdgePanGestureRecognizer(target: self, action: #selector(handleEdge(_:)))
        rightEdge.edges = .right
        add(rightEdge)
    }

    func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        true
    }

    private func point(_ g: UIGestureRecognizer) -> [String: Double] {
        let p = g.location(in: canvas)
        return ["x": Double(p.x / canvas.bounds.width), "y": Double(p.y / canvas.bounds.height)]
    }

    @objc private func handleTap(_ g: UITapGestureRecognizer) {
        guard g.state == .ended else { return }
        EventLog.shared.record("tap", ["fingers": g.numberOfTouchesRequired, "taps": g.numberOfTapsRequired, "at": point(g)],
                               display: "● 탭: 손가락 \(g.numberOfTouchesRequired)개 × \(g.numberOfTapsRequired)번")
    }

    @objc private func handleLongPress(_ g: UILongPressGestureRecognizer) {
        switch g.state {
        case .began:
            EventLog.shared.record("longPress", ["fingers": g.numberOfTouchesRequired, "at": point(g)],
                                   display: "◉ 롱프레스: 손가락 \(g.numberOfTouchesRequired)개")
        case .ended:
            EventLog.shared.record("longPressEnded", ["fingers": g.numberOfTouchesRequired], display: "◉ 롱프레스 끝")
        default: break
        }
    }

    @objc private func handleSwipe(_ g: UISwipeGestureRecognizer) {
        let name: String
        switch g.direction {
        case .left: name = "left"
        case .right: name = "right"
        case .up: name = "up"
        default: name = "down"
        }
        let arrow = ["left": "←", "right": "→", "up": "↑", "down": "↓"][name] ?? "?"
        EventLog.shared.record("swipe", ["fingers": g.numberOfTouchesRequired, "direction": name],
                               display: "\(arrow) 스와이프 \(name): 손가락 \(g.numberOfTouchesRequired)개")
    }

    @objc private func handlePinch(_ g: UIPinchGestureRecognizer) {
        pinchScale = g.scale
        refresh()
        switch g.state {
        case .began:
            EventLog.shared.record("pinchBegan", ["touches": g.numberOfTouches], display: "⤢ 핀치 시작")
        case .ended, .cancelled:
            EventLog.shared.record("pinch", ["scale": Double(g.scale), "velocity": Double(g.velocity)],
                                   display: String(format: "⤢ 핀치 끝: 배율 %.2f", g.scale))
        default: break
        }
    }

    @objc private func handleRotation(_ g: UIRotationGestureRecognizer) {
        rotationDegrees = g.rotation * 180 / .pi
        refresh()
        if g.state == .ended || g.state == .cancelled {
            EventLog.shared.record("rotation", ["degrees": Double(rotationDegrees)],
                                   display: String(format: "↻ 회전 끝: %.0f°", rotationDegrees))
        }
    }

    private var panMaxTouches = 0

    @objc private func handlePan(_ g: UIPanGestureRecognizer) {
        let t = g.translation(in: canvas)
        panMaxTouches = max(panMaxTouches, g.numberOfTouches)
        panInfo = String(format: "%.0f,%.0f (%d)", t.x, t.y, g.numberOfTouches)
        refresh()
        switch g.state {
        case .began:
            panMaxTouches = g.numberOfTouches
        case .ended, .cancelled:
            EventLog.shared.record("pan", ["dx": Double(t.x / canvas.bounds.width), "dy": Double(t.y / canvas.bounds.height),
                                           "maxTouches": panMaxTouches],
                                   display: String(format: "✥ 팬 끝: 손가락 최대 %d개, 이동 %.0f,%.0f", panMaxTouches, t.x, t.y))
            panMaxTouches = 0
        default: break
        }
    }

    @objc private func handleEdge(_ g: UIScreenEdgePanGestureRecognizer) {
        guard g.state == .began else { return }
        let edge = g.edges == .left ? "left" : "right"
        EventLog.shared.record("edgePan", ["edge": edge], display: "▕ 엣지 팬: \(edge == "left" ? "왼쪽" : "오른쪽")")
    }
}

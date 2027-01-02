public import ABCore

/// What a page shows that can tell a gate from ordinary content. It holds no form values.
public struct GateEvidence: Sendable, Equatable {
    public var title: String
    public var url: String
    /// The `src` of every frame element in the main document.
    public var frameURLs: [String]
    /// The values of `data-ab-gate` attributes in the main document.
    public var markers: [String]
    /// Parallel to frameURLs and markers. A hidden or offscreen element keeps its slot.
    public var frameRects: [ViewportRect?] = []
    public var markerRects: [ViewportRect?] = []
    /// Headings and control labels of the main document, each cut short.
    public var labels: [String]
    /// Short runs of body text: the text directly in the body and paragraphs that hold no form control.
    public var texts: [String]
    /// Lowercased `autocomplete` tokens of visible enabled inputs (never values).
    public var autocompletes: [String] = []
    /// Structural non-value input signals such as `"otp-input"` and `"card-input"`.
    public var inputSignals: [String] = []
    /// Visible enabled submit button labels, used for final checkout payment boundary detection.
    public var submitLabels: [String] = []
    /// Heading texts (`h1`–`h3`), kept separate from button labels to avoid gating cart buttons.
    public var headings: [String] = []
    /// True when `gateEvidenceScript` ran and populated `headings` (even if empty).
    public var headingsCollected: Bool = false

    public init(
        title: String = "",
        url: String = "",
        frameURLs: [String] = [],
        markers: [String] = [],
        labels: [String] = [],
        texts: [String] = [],
        autocompletes: [String] = [],
        inputSignals: [String] = [],
        submitLabels: [String] = [],
        headings: [String] = [],
        headingsCollected: Bool = false
    ) {
        self.title = title
        self.url = url
        self.frameURLs = frameURLs
        self.markers = markers
        self.labels = labels
        self.texts = texts
        self.autocompletes = autocompletes
        self.inputSignals = inputSignals
        self.submitLabels = submitLabels
        self.headings = headings
        self.headingsCollected = headingsCollected
    }
}

/// Decides whether a page is a CAPTCHA, anti-bot, sign-in, OTP, or payment gate that only a person may pass.
///
/// The detector only classifies. Nothing in this project answers, clicks through, waits out or works
/// around a gate: a detected gate pauses the agent with `human_required` so a person takes over.
public enum GateDetector {
    private static let challengeHosts = ["challenges.cloudflare.com"]
    private static let reCaptchaHosts: Set<String> = [
        "google.com", "www.google.com", "recaptcha.net", "www.recaptcha.net"
    ]
    private static let interstitialTitles: Set<String> = ["just a moment...", "just a moment…"]
    private static let humanCheckPhrase = "verify you are human"

    /// The gate `evidence` shows, or nil for an ordinary page. Pure: no I/O and no clock.
    public static func classify(_ evidence: GateEvidence, tab: TabID? = nil) -> GateInfo? {
        if let marker = evidence.markers.first {
            let kind = GateKind(rawValue: marker.lowercased()) ?? .captcha
            return GateInfo(kind: kind, marker: "data-ab-gate", tab: tab)
        }
        if let marker = challengeMarker(evidence) ?? siteChallengeMarker(evidence) {
            return GateInfo(kind: .captcha, marker: marker, tab: tab)
        }
        if let marker = signInWallMarker(evidence.url) {
            return GateInfo(kind: .auth, marker: marker, tab: tab)
        }
        for frame in evidence.frameURLs {
            if let marker = signInWallMarker(frame, embedded: true) {
                return GateInfo(kind: .auth, marker: marker, tab: tab)
            }
        }
        if let marker = otpMarker(evidence) {
            return GateInfo(kind: .otp, marker: marker, tab: tab)
        }
        if let marker = paymentMarker(evidence) {
            return GateInfo(kind: .payment, marker: marker, tab: tab)
        }
        return nil
    }

    /// The visible elements a person needs to see. A page-wide gate has no specific region.
    public static func region(_ evidence: GateEvidence) -> ViewportRect? {
        if !evidence.markers.isEmpty,
            let region = ViewportRect.union(evidence.markerRects.compactMap(validRect)) {
            return region
        }
        let matched = zip(evidence.frameURLs, evidence.frameRects).compactMap { frame, bounds -> ViewportRect? in
            guard let rect = validRect(bounds) else { return nil }
            guard challengeFrameMarker(frame) != nil || isReCaptchaChallengeFrame(frame)
                || siteFrameMarker(frame) != nil || signInWallMarker(frame, embedded: true) != nil
                || paymentFrameMarker(frame) != nil
            else { return nil }
            return rect
        }
        return ViewportRect.union(matched)
    }

    private static func validRect(_ rect: ViewportRect?) -> ViewportRect? {
        guard let rect, rect.isValid, rect.width >= 8, rect.height >= 8 else { return nil }
        return rect
    }

    private static func isReCaptchaChallengeFrame(_ url: String) -> Bool {
        guard let host = host(of: url), reCaptchaHosts.contains(host) else { return false }
        let lowered = url.lowercased()
        return lowered.contains("/recaptcha/") && lowered.contains("/bframe")
    }

    private static func challengeMarker(_ evidence: GateEvidence) -> String? {
        if let host = challengeHost(of: evidence.url) {
            return "url:\(host)"
        }
        for frame in evidence.frameURLs {
            if let marker = challengeFrameMarker(frame) { return marker }
        }
        if interstitialTitles.contains(trimmed(evidence.title.lowercased())) {
            return "title:just-a-moment"
        }
        let texts = [evidence.title] + evidence.labels
        if texts.contains(where: { $0.lowercased().contains(humanCheckPhrase) }) {
            return "text:verify-you-are-human"
        }
        return nil
    }

    private static func challengeFrameMarker(_ frame: String) -> String? {
        if let host = challengeHost(of: frame) { return "frame:\(host)" }
        if isReCaptchaWidget(frame) { return "frame:recaptcha" }
        if isHCaptchaWidget(frame) { return "frame:hcaptcha" }
        return nil
    }

    private static func challengeHost(of url: String) -> String? {
        guard let host = host(of: url) else { return nil }
        return challengeHosts.first { host == $0 || host.hasSuffix("." + $0) }
    }

    private static func isReCaptchaWidget(_ url: String) -> Bool {
        guard let host = host(of: url), reCaptchaHosts.contains(host) else { return false }
        let lowered = url.lowercased()
        return lowered.contains("/recaptcha/") && lowered.contains("/anchor") && !lowered.contains("size=invisible")
    }

    private static func isHCaptchaWidget(_ url: String) -> Bool {
        guard let host = host(of: url), host == "hcaptcha.com" || host.hasSuffix(".hcaptcha.com") else {
            return false
        }
        return !url.lowercased().contains("size=invisible")
    }

    private static func trimmed(_ text: String) -> String {
        var slice = text[...]
        while slice.first?.isWhitespace == true { slice = slice.dropFirst() }
        while slice.last?.isWhitespace == true { slice = slice.dropLast() }
        return String(slice)
    }

    static func host(of url: String) -> String? {
        location(of: url)?.host
    }

    static func location(of url: String) -> WebLocation? {
        let lowered = url.lowercased()
        let rest: Substring
        if lowered.hasPrefix("https://") {
            rest = lowered.dropFirst(8)
        } else if lowered.hasPrefix("http://") {
            rest = lowered.dropFirst(7)
        } else {
            return nil
        }
        let authority = rest.prefix { $0 != "/" && $0 != "?" && $0 != "#" }
        let hostAndPort = authority.split(separator: "@").last.map(String.init) ?? ""
        let host = hostAndPort.split(separator: ":").first.map(String.init) ?? ""
        let path = rest.dropFirst(authority.count).prefix { $0 != "?" && $0 != "#" }
        return host.isEmpty ? nil : WebLocation(host: host, path: String(path))
    }

    struct WebLocation: Sendable, Equatable {
        var host: String
        var path: String
    }
}

// MARK: - Gates of particular sites

extension GateDetector {
    private static let alibabaPunishPath = "/_____tmd_____/punish"
    private static let alibabaHosts = [
        "aliexpress.com", "aliexpress.us", "alibaba.com", "alicdn.com", "aliyun.com", "taobao.com", "tmall.com"
    ]
    private static let alibabaWidgetWords = ["captcha", "nocaptcha", "/nc/", "punish"]
    private static let sliderPhrases = ["slide to verify", "슬라이드하여 인증"]
    private static let trafficPhrase = "unusual traffic from your"
    private static let naverCaptchaPhrase = "자동입력방지"
    private static let naverSecurityPhrase = "보안절차"
    private static let naverSignInHost = "nid.naver.com"
    private static let captchaWords = ["captcha", "캡차", "보안문자", naverCaptchaPhrase]
    private static let akamaiPhrases = ["don't have permission to access", "errors.edgesuite.net"]

    private static let signInWalls: [(host: String, paths: [String])] = [
        (naverSignInHost, ["/nidlogin"]),
        ("login.aliexpress.com", []),
        ("login.taobao.com", []),
        ("accounts.google.com", ["/v3/signin", "/signin/", "/servicelogin", "/interactivelogin"]),
        ("accounts.kakao.com", ["/login"])
    ]

    static func siteChallengeMarker(_ evidence: GateEvidence) -> String? {
        if isAlibabaPunish(evidence.url) { return "url:alibaba-punish" }
        for frame in evidence.frameURLs {
            if let marker = siteFrameMarker(frame) { return marker }
        }
        let shown = ([evidence.title] + evidence.labels).map(folded)
        if shown.contains(where: { text in sliderPhrases.contains { text.contains($0) } }) {
            return "text:slide-to-verify"
        }
        let all = shown + evidence.texts.map(folded)
        if all.contains(where: { $0.contains(trafficPhrase) }) { return "text:unusual-traffic" }
        return naverMarker(evidence, shown: shown, all: all) ?? akamaiMarker(evidence, texts: all)
    }

    private static func naverMarker(_ evidence: GateEvidence, shown: [String], all: [String]) -> String? {
        let compact = shown.map { $0.filter { !$0.isWhitespace } }
        if compact.contains(where: { $0.contains(naverCaptchaPhrase) }) { return "text:naver-captcha" }
        let onSignInHost = host(of: evidence.url) == naverSignInHost
        if onSignInHost, evidence.url.lowercased().contains("captcha") { return "url:naver-captcha" }
        guard compact.contains(where: { $0.contains(naverSecurityPhrase) }) else { return nil }
        let namesCaptcha = all.contains { text in
            let packed = text.filter { !$0.isWhitespace }
            return captchaWords.contains { packed.contains($0) }
        }
        return onSignInHost || namesCaptcha ? "text:naver-security" : nil
    }

    private static func akamaiMarker(_ evidence: GateEvidence, texts: [String]) -> String? {
        guard trimmed(evidence.title.lowercased()) == "access denied" else { return nil }
        let refused = texts.contains { text in akamaiPhrases.contains { text.contains($0) } }
        return refused ? "text:akamai-access-denied" : nil
    }

    static func signInWallMarker(_ url: String, embedded: Bool = false) -> String? {
        guard let location = location(of: url) else { return nil }
        for wall in signInWalls where wall.host == location.host {
            let path = wall.paths.first { location.path.hasPrefix($0) }
            guard wall.paths.isEmpty || path != nil else { return nil }
            return embedded ? "frame:\(wall.host)" : "url:\(wall.host)\(path ?? "")"
        }
        return nil
    }

    private static func siteFrameMarker(_ frame: String) -> String? {
        if isAlibabaPunish(frame) { return "frame:alibaba-punish" }
        if isHost(frame, in: ["geetest.com"]) { return "frame:geetest" }
        if isAlibabaCaptchaWidget(frame) { return "frame:alibaba-captcha" }
        return nil
    }

    private static func isAlibabaPunish(_ url: String) -> Bool {
        guard let location = location(of: url) else { return false }
        return location.path.contains(alibabaPunishPath) || url.lowercased().contains("punish?x5secdata")
    }

    private static func isAlibabaCaptchaWidget(_ url: String) -> Bool {
        guard isHost(url, in: alibabaHosts) else { return false }
        let lowered = url.lowercased()
        return alibabaWidgetWords.contains { lowered.contains($0) }
    }

    private static func isHost(_ url: String, in hosts: [String]) -> Bool {
        guard let host = host(of: url) else { return false }
        return hosts.contains { host == $0 || host.hasSuffix("." + $0) }
    }

    private static func folded(_ text: String) -> String {
        text.lowercased().replacing("’", with: "'")
    }
}

// MARK: - OTP & Payment checkout gates

extension GateDetector {
    private static let cardAutocompletes: Set<String> = [
        "cc-number", "cc-csc", "cc-exp", "cc-exp-month", "cc-exp-year"
    ]
    private static let otpPhrases = [
        "2-step verification", "two-factor authentication", "enter verification code",
        "2단계 인증", "인증번호 입력"
    ]
    private static let dedicatedPaymentHosts = ["checkout.stripe.com", "pay.toss.im"]
    private static let multiPurposePaymentHosts = [
        "tosspayments.com", "inicis.com", "kcp.co.kr", "nicepay.co.kr",
        "pay.naver.com", "payco.com", "pay.samsung.com", "applepay.cdn-apple.com"
    ]
    private static let paymentPathTokens = ["/pay", "/checkout", "/order", "/billing", "/auth"]
    private static let checkoutPaths = ["/checkout", "/order/pay", "/payment"]
    private static let checkoutHeadings = ["주문/결제", "주문결제", "주문서", "checkout"]
    private static let finalSubmitPhrases = [
        "place your order", "place order", "pay now", "complete purchase", "authorize payment",
        "결제하기", "지금 결제", "주문 및 결제"
    ]

    static func otpMarker(_ evidence: GateEvidence) -> String? {
        if evidence.autocompletes.contains("one-time-code") {
            return "input:one-time-code"
        }
        if evidence.inputSignals.contains("otp-input") {
            return "input:otp-field"
        }
        let shown = ([evidence.title] + evidence.labels).map(folded)
        if shown.contains(where: { text in otpPhrases.contains { text.contains($0) } }) {
            return "text:otp-verification"
        }
        return nil
    }

    static func paymentMarker(_ evidence: GateEvidence) -> String? {
        if evidence.autocompletes.contains(where: cardAutocompletes.contains) {
            return "input:cc-autocomplete"
        }
        if evidence.inputSignals.contains("card-input") {
            return "input:card-field"
        }
        if let marker = paymentURLMarker(evidence.url, prefix: "url") {
            return marker
        }
        for frame in evidence.frameURLs {
            if let marker = paymentFrameMarker(frame) { return marker }
        }
        let inCheckout = isCheckoutContext(evidence)
        let submits = evidence.submitLabels.map(folded)
        if inCheckout, submits.contains(where: { text in finalSubmitPhrases.contains { text.contains($0) } }) {
            return "checkout:submit-payment"
        }
        return nil
    }

    private static func paymentFrameMarker(_ frame: String) -> String? {
        let lowered = frame.lowercased()
        if lowered.contains("js.stripe.com") && lowered.contains("/elements-inner-") {
            return "frame:stripe-card"
        }
        if lowered.contains("paypal.com/checkoutnow") || lowered.contains("paypal.com/smart/buttons") {
            return "frame:paypal-checkout"
        }
        return paymentURLMarker(frame, prefix: "frame", requirePathForMultiPurpose: false)
    }

    private static func paymentURLMarker(
        _ url: String, prefix: String, requirePathForMultiPurpose: Bool = true
    ) -> String? {
        guard let loc = location(of: url) else { return nil }
        if let hit = dedicatedPaymentHosts.first(where: { loc.host == $0 || loc.host.hasSuffix("." + $0) }) {
            return "\(prefix):\(hit)"
        }
        guard let hit = multiPurposePaymentHosts.first(where: { loc.host == $0 || loc.host.hasSuffix("." + $0) }) else {
            return nil
        }
        if !requirePathForMultiPurpose || paymentPathTokens.contains(where: { loc.path.contains($0) }) {
            return "\(prefix):\(hit)"
        }
        return nil
    }

    private static func isCheckoutContext(_ evidence: GateEvidence) -> Bool {
        if let path = location(of: evidence.url)?.path, checkoutPaths.contains(where: { path.contains($0) }) {
            return true
        }
        let source = evidence.headingsCollected ? evidence.headings : evidence.labels
        let headings = ([evidence.title] + source).map(folded)
        return headings.contains { text in checkoutHeadings.contains { text.contains($0) } }
    }
}

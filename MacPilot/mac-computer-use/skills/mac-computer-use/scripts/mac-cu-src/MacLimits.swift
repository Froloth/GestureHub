/// Limits and defaults of the Mac tools. The code and the entries in `Catalog/` both read them from here.
///
/// The extension has two of them once more in `background.js`, and a test compares these. This file is not in `Catalog/`,
/// because the standalone build compiles this folder only, and it needs no other file, because some checks compile a
/// few files alone.
enum MacLimits {
    static let open = Double.infinity

    // The queue between sessions
    static let queueSeconds = 0.0...120.0
    static let queueDefault = 15.0
    static let tutorQueueDefault = 0.0
    /// What a call waits for an app, a browser or the front after the queue.
    static let sectionSeconds = 120
    static let approvalSeconds = 180
    static let settingsSeconds = 3
    static let quitSeconds = 5

    // Reading a window
    static let treeElements = 1500
    static let treeDepth = 60
    static let treeText = 160
    static let guideBoxes = 50
    static let pictureWidth = 1280

    // Actions
    static let waitSeconds = 0.0...10.0
    static let waitDefault = 1.0
    static let leastPages = 0.1
    static let pages = 1.0
    static let dragSteps = 10
    static let chainSeconds = 30
    static let receiptSeconds = 30

    // Browser
    static let pageWait = 0.5...30.0
    static let pageWaitDefault = 10.0
    static let loadSeconds = 15
    static let pageText = 4000
    static let pageElements = 500
    static let pageLabel = 80
    static let pageAddress = 120
    /// The least and the most are the decision of row mac-H12.
    static let rows = 1.0...500.0
    static let rowsDefault = 50
    /// Also in background.js, as the next one.
    static let keptRequests = 500
    static let keptMessages = 300
    static let bodyText = 20_000
    static let cookieText = 60
    /// Only in background.js.
    static let extensionIdleMinutes = 5

    // Walkthrough
    static let mostSteps = 20
    static let steps = 1.0...Double(mostSteps)
    static let stepTitle = 240
    static let stepDetail = 2000
    static let stepLabel = 80
    static let rectSide = 20_000.0
    static let searchedElements = 2500
    static let pollSeconds = 0.35
    static let advanceSeconds = 0.9
    static let tutorWait = 1.0...120.0
    static let tutorWaitDefault = 30.0

    static func within(_ limits: ClosedRange<Double>, _ value: Double) -> Double {
        min(max(value, limits.lowerBound), limits.upperBound)
    }
}

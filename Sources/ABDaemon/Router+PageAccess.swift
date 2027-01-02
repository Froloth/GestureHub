internal import ABCore
internal import ABProtocol

extension Router {
    /// Classify the operation, including the parameter variants that don't touch the document.
    enum PageAccess: Sendable {
        case leavesOrLists, content, input, noContent, session
    }

    static func access(_ method: RPCMethod, params: JSONValue? = nil) -> PageAccess {
        switch method {
        case .pageOpen, .pageBack, .pageForward, .pageReload, .tabList, .tabNew, .tabSwitch, .tabClose:
            return .leavesOrLists
        case .pageSnapshot, .pageRead, .pageTranscript, .pageGet, .pageScreenshot, .pagePDF, .storageList,
            .storageGet, .storageSet, .storageDelete, .storageClear, .cookieList, .consoleList, .networkList,
            .networkHar, .dialogStatus, .clipboardRead, .historyList:
            return .content
        case .pageClick, .pageFill, .pageType, .pagePress, .pageHover, .pageSelect, .pageDrag, .pageScroll,
            .pageUpload, .pageEval, .pageWait, .dialogAccept, .pageMedia, .pageFrames, .pageFeed,
            .downloadStart, .clipboardWrite:
            return .input
        case .dialogDismiss, .emulateViewport, .emulateUserAgent, .emulateReset, .routeAdd, .routeList,
            .routeRemove, .routeClear, .consoleCapture, .consoleClear, .networkClear, .cookieClear,
            .permissionsGrant, .permissionsReset, .permissionsGeolocation:
            return .noContent
        case .cookieSet, .cookieDelete:
            return params?["url"]?.stringValue == nil && params?["domain"]?.stringValue == nil ? .input : .noContent
        case .pageScreencast:
            return params?["action"] == "stop" ? .noContent : .content
        case .controlHumanInput:
            return humanAccess(HumanAction(rawValue: params?["action"]?.stringValue ?? "") ?? .click)
        case .hello, .daemonStatus, .daemonStop, .sessionOpen, .sessionList, .sessionClose, .sessionResume,
            .sessionRelaunch, .sessionConnect, .downloadList, .downloadWait, .eventsList, .eventsSubscribe,
            .controlStatus, .controlRequestHuman, .controlTakeover, .controlHandback, .controlWaitHumanDone,
            .traceStart, .traceStop, .recordStart, .recordStop, .recordStatus,
            .bookmarksList, .bookmarksAdd, .bookmarksRemove:
            return .session
        }
    }

    static func humanAccess(_ action: HumanAction) -> PageAccess {
        switch action {
        case .navigate, .back, .forward, .reload, .tabSwitch, .tabNew, .tabClose: .leavesOrLists
        case .mouseUp, .dialogDismiss: .noContent
        case .click, .fill, .type, .press, .mouseClick, .mouseScroll, .select, .insertText, .mouseDrag,
            .mouseDown, .mouseMove, .mouseDragMove, .dialogAccept: .input
        }
    }
}

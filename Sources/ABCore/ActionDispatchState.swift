/// An engine expires a pending command at its deadline. Once sent, the command
/// may have taken effect even if the engine never receives a reply.
package enum ActionDispatchState: Sendable {
    case pending, sent, expired

    package mutating func begin() -> Result<Void, ABError> {
        guard self == .pending else {
            return .failure(ABError(.timeout, "Browser command expired before dispatch"))
        }
        self = .sent
        return .success(())
    }

    package mutating func expire() -> Bool {
        if self == .pending { self = .expired }
        return self == .sent
    }
}

extension ABError {
    package func afterNavigation() -> Self {
        var failure = self
        failure.details = (details ?? [:]).merging(["sent": .string("navigation")]) { _, new in new }
        return failure
    }
}

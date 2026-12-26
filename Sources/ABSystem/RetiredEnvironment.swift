internal import ABCore

/// The error line for the first retired `froloth-browser` variable set in `environment`, or nil. The `browser` tool
/// path checks it before it starts the daemon, which refuses these variables with no terminal to say why.
public func retiredEnvironmentError(_ environment: [String: String]) -> String? {
    let setsRetired = AppPaths.retiredEnvironment.contains { environment[$0.name]?.isEmpty == false }
    do {
        _ = try AppPaths.resolve(environment: environment, userHome: CurrentProcess.userHomeDirectory)
        return nil
    } catch where setsRetired {
        return "error: \(error.message)" + (error.hint.map { "\nhint: \($0)" } ?? "")
    } catch {
        return nil
    }
}

/// Builds `CommandSpec` trees and live `BoundField` lists from `ParsableCommand` types via `Mirror`.
enum CommandReflection {
    static func boundFields(of instance: some ParsableArguments) -> [BoundField] {
        var result: [BoundField] = []
        let mirror = Mirror(reflecting: instance)
        for child in mirror.children {
            guard let rawLabel = child.label else { continue }
            let propertyName = rawLabel.hasPrefix("_") ? String(rawLabel.dropFirst()) : rawLabel
            if let group = child.value as? any OptionGroupReflectable {
                result.append(contentsOf: group.collectBoundFields())
            } else if let field = child.value as? any FieldReflectable {
                result.append(field.makeBoundField(propertyName: propertyName))
            }
        }
        return result
    }

    static func commandSpec(
        for type: any ParsableCommand.Type,
        parentPath: [String] = [],
        inheritedVersion: String = ""
    ) -> CommandSpec {
        let config = type.configuration
        let name = CLIIdentifier.resolvedName(for: type)
        let path = parentPath + [name]
        let version = config.version.isEmpty ? inheritedVersion : config.version
        let instance = type.init()
        let fields = boundFields(of: instance)
        var spec = CommandSpec(
            name: name,
            path: path,
            abstract: config.abstract,
            discussion: config.discussion,
            version: version
        )
        spec.parameters = fields.map(\.spec)
        spec.subcommands = config.subcommands.map { child in
            commandSpec(for: child, parentPath: path, inheritedVersion: version)
        }
        return spec
    }
}

extension ParsableCommand {
    /// Structured specification of this command's options, types, defaults, help lines, and subcommands.
    public static var commandSpec: CommandSpec {
        CommandReflection.commandSpec(for: Self.self)
    }
}

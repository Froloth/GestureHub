import HubCatalog

extension DeviceAction: CatalogAction {
    func run(_ arguments: Arguments, on call: SimulatorCall) throws -> GestureMCPServer.Output {
        try call.server.deviceTool(self, arguments)
    }
}

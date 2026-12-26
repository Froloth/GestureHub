/// What `browserctl remote` uses when an option is absent. Its parser and its help read it here.
public enum RemoteDefaults {
    public static let port: UInt16 = 49_588
    /// Seconds that an offer lives.
    public static let ttl = 300
    public static let ttlRange = 30...3600
    public static let hostname = "browserhub-mac"
    public static let authKeyVariable = "SWIFTAIL_AUTH_KEY"
}

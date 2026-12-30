/// The only place that holds the name of the app. The build script reads it from here too.
/// `id` names the settings folder and the keychain entries: changing it later leaves saved servers behind.
public enum Brand {
    public static let name = "AgentFTP"
    public static let id = "agentftp"
    public static let version = "0.3.0"
}

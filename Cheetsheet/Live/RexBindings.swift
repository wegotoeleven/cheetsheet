import Foundation

/// Reads the key bindings you've added to Rex, in init.lua or recorded in Rex itself.
///
/// Rex's own shortcuts are on its menus, which Cheetsheet already reads. Rex has no file
/// listing every binding, but its server answers `client.keymap` with the bindings in
/// effect beyond those, so that's asked instead of parsing Lua.
nonisolated enum RexBindings {
    static let bundleID = "com.superlogical.rex"

    struct Binding: Decodable, Equatable {
        let keys: [String]?
        let action: String
        let mode: String?
    }

    private struct Keymap: Decodable { let bindings: [Binding]? }
    private struct Actions: Decodable { let actions: [Action] }
    private struct Action: Decodable { let name: String; let title: String? }
    private struct Clients: Decodable { let clients: [Client] }
    private struct Client: Decodable {
        struct Info: Decodable { let kind: String?; let platform: String?; let label: String? }
        let info: Info
        let connection_state: String?
    }

    private static let initFile = ".config/rex/init.lua"
    /// Shortcuts recorded in Rex's settings don't touch init.lua, so the cache also expires.
    private static let cache = ConfigCache<ConfigBindings>(maxAge: 60)

    /// The `rex` command, from the PATH folders or inside the app.
    static func executable() -> String? {
        ProcessRunner.find("rex") ?? [
            "/Applications/Rex.app/Contents/Helpers/Rex Server.rex/Contents/MacOS/rex",
        ].first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    @Sendable static func load() -> ConfigBindings? {
        guard let rex = executable() else { return nil }
        let config = FileManager.default.homeDirectoryForCurrentUser.appending(path: initFile)
        return cache.value(for: [config.resolvingSymlinksInPath(), URL(fileURLWithPath: rex)]) {
            // Ask as this Mac's Rex app, so its recorded shortcuts and action titles are included.
            let client = run(rex, ["client", "ls", "--json"]).flatMap { (clients: Clients) in
                clients.clients.first {
                    $0.info.kind == "app" && $0.info.platform == "macos" && $0.connection_state == "connected"
                }?.info.label
            }
            let target = client.map { ["-C", $0] } ?? []
            guard let keymap: Keymap = run(rex, target + ["api", "call", "client.keymap"]) else { return nil }
            let actions: Actions? = run(rex, target + ["actions", "--json"])
            let titles = Dictionary(actions?.actions.compactMap { a in a.title.map { (a.name, $0) } } ?? [],
                                    uniquingKeysWith: { first, _ in first })
            return resolve(keymap.bindings ?? [], titles: titles)
        }
    }

    /// Turns Rex's bindings into overlay rows, separate from running rex so it can be tested.
    static func resolve(_ bindings: [Binding], titles: [String: String]) -> ConfigBindings {
        let items = bindings.compactMap { binding -> ConfigBindings.Item? in
            guard let keys = binding.keys, !keys.isEmpty else { return nil }
            return ConfigBindings.Item(title: titles[binding.action] ?? title(binding.action),
                                       keys: keys.map(display), isCustom: true,
                                       note: binding.mode.map { "In \($0) mode" })
        }
        return ConfigBindings(source: "Rex", items: items)
    }

    /// "client.quick_terminal.toggle" → "Quick terminal toggle", for actions Rex gives no title.
    static func title(_ action: String) -> String {
        let words = action.split(separator: ".").drop { $0 == "client" }
            .joined(separator: " ").replacingOccurrences(of: "_", with: " ")
        return words.prefix(1).uppercased() + words.dropFirst()
    }

    /// Rex writes keys as "cmd+shift+k", like herdr, and "cmd+[KeyK]" for a key by position.
    static func display(_ key: String) -> String {
        let plain = key.replacingOccurrences(of: #"\[Key([A-Z])\]"#, with: "$1", options: .regularExpression)
            .replacingOccurrences(of: #"\[Digit([0-9])\]"#, with: "$1", options: .regularExpression)
        return HerdrBindings.display(plain)
    }

    private static func run<T: Decodable>(_ rex: String, _ arguments: [String]) -> T? {
        ProcessRunner.run(rex, arguments).flatMap { try? JSONDecoder().decode(T.self, from: Data($0.utf8)) }
    }
}

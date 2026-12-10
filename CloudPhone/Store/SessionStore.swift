import Foundation

/// 全局会话状态
@MainActor
final class SessionStore: ObservableObject {
    @Published var serverInput: String {
        didSet { UserDefaults.standard.set(serverInput, forKey: "server_input") }
    }
    @Published var token: String? {
        didSet {
            if let t = token { UserDefaults.standard.set(t, forKey: "auth_token") }
            else { UserDefaults.standard.removeObject(forKey: "auth_token") }
        }
    }
    @Published var username: String = ""

    init() {
        self.serverInput = UserDefaults.standard.string(forKey: "server_input") ?? ""
        self.token = UserDefaults.standard.string(forKey: "auth_token")
        if let u = UserDefaults.standard.string(forKey: "username") { self.username = u }
    }

    var endpoint: ServerEndpoint? { ServerEndpoint.parse(serverInput) }

    func login(token: String, username: String) {
        self.token = token
        self.username = username
        UserDefaults.standard.set(username, forKey: "username")
    }

    func logout() {
        token = nil
        username = ""
        UserDefaults.standard.removeObject(forKey: "username")
    }
}

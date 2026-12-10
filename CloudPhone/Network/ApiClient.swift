import Foundation

/// REST API 客户端：Bearer token、错误处理、TOFU 证书锁定
final class ApiClient {

    let endpoint: ServerEndpoint
    private let session: URLSession
    private var token: String?

    init(endpoint: ServerEndpoint, token: String? = nil) {
        self.endpoint = endpoint
        self.token = token
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = 30
        self.session = URLSession(configuration: config,
                                  delegate: PinningDelegate(endpoint: endpoint),
                                  delegateQueue: nil)
    }

    func setToken(_ token: String?) { self.token = token }

    // MARK: - 基础请求

    private func request(_ path: String,
                         method: String = "GET",
                         body: [String: Any]? = nil,
                         auth: Bool = true) async throws -> String {
        guard let url = URL(string: endpoint.url(path)) else {
            throw APIError.parse("URL 构造失败: \(path)")
        }
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        req.setValue("WebrtcPhone-iOS/1.0", forHTTPHeaderField: "User-Agent")
        if auth {
            guard let token = token else { throw APIError.unauthorized("") }
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        if let body = body {
            req.httpBody = try? JSONSerialization.data(withJSONObject: body)
        }

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: req)
        } catch {
            throw APIError.network(error.localizedDescription)
        }

        let text = String(data: data, encoding: .utf8) ?? ""
        guard let http = response as? HTTPURLResponse else {
            throw APIError.network("无效响应")
        }
        switch http.statusCode {
        case 200..<300: return text
        case 401: throw APIError.unauthorized(Self.errorText(text))
        case 403: throw APIError.forbidden(Self.errorText(text))
        case 404: throw APIError.http(404, "资源不存在")
        default: throw APIError.http(http.statusCode, Self.errorText(text))
        }
    }

    // MARK: - 认证

    func login(username: String, password: String) async throws -> LoginResponse {
        let text = try await request("/api/login", method: "POST",
                                     body: ["username": username, "password": password],
                                     auth: false)
        guard let data = text.data(using: .utf8) else { throw APIError.parse("登录响应为空") }
        do {
            let result = try JSONDecoder().decode(LoginResponse.self, from: data)
            self.token = result.token
            return result
        } catch {
            throw APIError.parse("登录响应格式错误: \(error.localizedDescription)")
        }
    }

    func logout() async {
        _ = try? await request("/api/logout", method: "POST", body: [:])
        token = nil
    }

    // MARK: - 设备

    func devices() async throws -> [Device] {
        // 注意：/devices 路径没有 /api 前缀
        let text = try await request("/devices")
        guard let data = text.data(using: .utf8) else { return [] }
        if text.trimmingCharacters(in: .whitespaces) == "null" { return [] }
        do {
            return try JSONDecoder().decode([Device].self, from: data)
        } catch {
            throw APIError.parse("设备列表格式错误: \(error.localizedDescription)")
        }
    }

    // MARK: - 工具

    private static func errorText(_ body: String) -> String {
        let t = body.trimmingCharacters(in: .whitespaces)
        if t.isEmpty { return "" }
        if t.hasPrefix("{"), let json = try? JSONSerialization.jsonObject(with: Data(t.utf8)) as? [String: Any] {
            if let msg = json["error"] as? String, !msg.isEmpty { return translate(msg) }
            if let msg = json["msg"] as? String, !msg.isEmpty { return translate(msg) }
        }
        return translate(String(t.prefix(200)))
    }

    private static func translate(_ msg: String) -> String {
        switch msg.trimmingCharacters(in: .whitespaces) {
        case "Invalid username or password": return "用户名或密码错误"
        case "Username and password are required": return "请输入用户名和密码"
        case "Unauthorized": return "登录已失效，请重新登录"
        case "Forbidden": return "无权限执行此操作"
        default: return msg.trimmingCharacters(in: .whitespaces)
        }
    }
}

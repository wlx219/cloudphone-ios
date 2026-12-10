import SwiftUI

struct LoginView: View {
    @EnvironmentObject var store: SessionStore
    @State private var username = ""
    @State private var password = ""
    @State private var server = ""
    @State private var busy = false
    @State private var error: String?
    @State private var showResetTrust = false

    var body: some View {
        VStack(spacing: 20) {
            Text("CloudPhone").font(.largeTitle).fontWeight(.bold)
            Text("远程 Android 云手机").font(.subheadline).foregroundColor(.secondary)

            VStack(alignment: .leading, spacing: 8) {
                Text("服务器地址").font(.caption).foregroundColor(.secondary)
                TextField("192.168.1.2:9443 或 https://host:8443", text: $server)
                    .textFieldStyle(.roundedBorder)
                    .autocapitalization(.none)
                    .disableAutocorrection(true)
                    .keyboardType(.URL)
                    .onAppear { server = store.serverInput }

                Text("用户名").font(.caption).foregroundColor(.secondary)
                TextField("用户名", text: $username)
                    .textFieldStyle(.roundedBorder)
                    .autocapitalization(.none)
                    .disableAutocorrection(true)
                    .textContentType(.username)

                Text("密码").font(.caption).foregroundColor(.secondary)
                SecureField("密码", text: $password)
                    .textFieldStyle(.roundedBorder)
                    .textContentType(.password)
            }

            if let error = error {
                Text(error).font(.caption).foregroundColor(.red).multilineTextAlignment(.center)
            }

            Button {
                Task { await login() }
            } label: {
                if busy { ProgressView() } else { Text("登录").fontWeight(.semibold) }
            }
            .buttonStyle(.borderedProminent)
            .disabled(busy || username.isEmpty || password.isEmpty || server.isEmpty)

            Button("重置证书信任") { showResetTrust = true }
                .font(.caption).foregroundColor(.secondary)
        }
        .padding(24)
        .alert("重置证书信任", isPresented: $showResetTrust) {
            Button("取消", role: .cancel) {}
            Button("重置", role: .destructive) {
                if let ep = ServerEndpoint.parse(server.isEmpty ? store.serverInput : server) {
                    PinningDelegate.reset(endpoint: ep)
                    error = "已重置，下次连接将重新信任证书"
                }
            }
        } message: {
            Text("更换服务端证书后使用。重置后首次连接会信任新证书。")
        }
    }

    private func login() async {
        guard let endpoint = ServerEndpoint.parse(server) else {
            error = "服务器地址格式不正确"
            return
        }
        busy = true; error = nil
        do {
            let client = ApiClient(endpoint: endpoint)
            let result = try await client.login(username: username, password: password)
            store.serverInput = server
            store.login(token: result.token, username: result.username)
        } catch {
            self.error = error.localizedDescription
        }
        busy = false
    }
}

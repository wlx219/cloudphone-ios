import SwiftUI

struct DeviceListView: View {
    @EnvironmentObject var store: SessionStore
    @State private var devices: [Device] = []
    @State private var busy = false
    @State private var error: String?
    @State private var selected: Device?

    var body: some View {
        NavigationStack {
            List {
                if let error = error {
                    Section {
                        Text(error).foregroundColor(.red).font(.caption)
                    }
                }
                ForEach(devices) { device in
                    Button {
                        selected = device
                    } label: {
                        HStack {
                            Circle()
                                .fill(device.online ? Color.green : Color.gray)
                                .frame(width: 10, height: 10)
                            VStack(alignment: .leading) {
                                Text(device.displayName).font(.headline)
                                Text("\(device.info.title) · \(device.online ? "在线" : "离线")")
                                    .font(.caption).foregroundColor(.secondary)
                                if device.inUse {
                                    Text("使用中 (\(device.clientCount))")
                                        .font(.caption2).foregroundColor(.orange)
                                }
                            }
                            Spacer()
                            Image(systemName: "chevron.right").foregroundColor(.secondary)
                        }
                        .padding(.vertical, 4)
                    }
                    .disabled(!device.online)
                }
            }
            .navigationTitle("云手机")
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("退出") { store.logout() }
                }
            }
            .task { await load() }
            .refreshable { await load() }
            .overlay {
                if busy { ProgressView() }
            }
            .sheet(item: $selected) { device in
                StreamView(device: device)
                    .environmentObject(store)
            }
        }
    }

    private func load() async {
        guard let endpoint = store.endpoint else { return }
        busy = true; error = nil
        do {
            let client = ApiClient(endpoint: endpoint, token: store.token)
            devices = try await client.devices()
        } catch {
            self.error = error.localizedDescription
        }
        busy = false
    }
}

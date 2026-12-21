import SwiftUI
import UserNotifications

final class FeedbackDelegate: NSObject, UIApplicationDelegate, ObservableObject {
    @Published var token: String?
    @Published var failed = false
    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken data: Data) {
        token = data.map { String(format: "%02x", $0) }.joined()
    }
    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        failed = true
    }
}

private struct Ticket: Decodable, Identifiable {
    struct Reply: Decodable { let body, created: String }
    let id, body, device, created: String
    var category, status: String
    let replies: [Reply]
    let revision: Int
    let photo: String?
    let attached: Bool
}
private let types = ["bug":"功能异常","account":"账号登录","billing":"购买与订阅","idea":"功能建议","other":"其他"]
private let statuses = ["open":"待处理","processing":"处理中","resolved":"已解决"]

struct FeedbackInbox: View {
    @EnvironmentObject private var state: AdminState
    @EnvironmentObject private var push: FeedbackDelegate
    let app: Application
    @State private var tickets: [Ticket] = []
    @State private var status = ""
    @State private var offset = 0
    @State private var enabled = UserDefaults.standard.string(forKey: "feedback.device") != nil
    @State private var registering = false
    var body: some View {
        List {
            Button(enabled ? "关闭新反馈提醒" : "开启新反馈提醒") {
                Task {
                    if enabled, let token = UserDefaults.standard.string(forKey: "feedback.device") {
                        await register(token, false)
                    } else {
                        guard (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert,.sound])) == true else {
                            state.message = "请在系统设置中允许通知"; return
                        }
                        registering = true
                        push.failed = false
                        push.token = nil
                        UIApplication.shared.registerForRemoteNotifications()
                    }
                }
            }.disabled(registering)
            Picker("状态", selection: $status) {
                Text("全部").tag("")
                ForEach(statuses.keys.sorted(),id:\.self) { Text(statuses[$0]!).tag($0) }
            }
            ForEach(tickets) { t in
                NavigationLink {
                    TicketDetail(app: app, ticket: t)
                } label: {
                    VStack(alignment: .leading) {
                        Text("\(types[t.category] ?? "") · \(statuses[t.status] ?? "") · \(t.created.prefix(10))").font(.caption)
                        Text(t.body).lineLimit(2)
                        if t.attached { Image(systemName:"photo") }
                    }
                }
            }
            if tickets.isEmpty && !state.busy { Text("暂无反馈") }
            if offset > 0 { Button("上一页") { Task { await load(offset-25) } } }
            if tickets.count == 25 { Button("下一页") { Task { await load(offset+25) } } }
        }
        .navigationTitle("客户反馈")
        .task { await load(offset) }
        .refreshable { await load(0) }
        .onChange(of: status) { Task { await load(0) } }
        .onChange(of: push.token) {
            if registering, let token = push.token { Task { await register(token,true) } }
        }
        .onChange(of: push.failed) {
            if push.failed { registering = false; state.message = "未能注册推送，请检查签名和网络" }
        }
    }
    private func register(_ token: String,_ enable: Bool) async {
        #if FEEDBACK_PRODUCTION
        let sandbox = false
        #else
        let sandbox = true
        #endif
        defer { registering = false }
        await state.run {
            let _: Bool = try await state.api.rpc("admin_feedback_device", [
                "p_app":.string(app.id),"p_token":.string(token),"p_sandbox": enable ? .bool(sandbox) : .null])
            UserDefaults.standard.set(enable ? token : nil, forKey:"feedback.device")
            enabled = enable
        }
    }
    private func load(_ page: Int) async {
        await state.run {
            tickets = try await state.api.rpc("admin_feedback", ["p_app":.string(app.id),"p_offset":.number(Double(page)),
                "p_status":status.isEmpty ? .null : .string(status)])
            offset = page
        }
    }
}

private struct TicketDetail: View {
    @EnvironmentObject private var state: AdminState
    let app: Application
    @State var ticket: Ticket
    @State private var reply = ""
    @State private var ready = false
    var body: some View {
        Form {
            Section("客户反馈") {
                Text(ticket.body).textSelection(.enabled)
                Text(ticket.device).font(.caption)
                if let raw = ticket.photo, let data = Data(base64Encoded:raw), let image = UIImage(data:data) {
                    Image(uiImage:image).resizable().scaledToFit()
                }
            }
            ForEach(ticket.replies.indices,id:\.self) { i in
                Section("回复 · \(ticket.replies[i].created.prefix(10))") { Text(ticket.replies[i].body) }
            }
            Section {
                Picker("分类", selection:$ticket.category) {
                    ForEach(types.keys.sorted(),id:\.self) { Text(types[$0]!).tag($0) }
                }
                Picker("状态", selection:$ticket.status) {
                    ForEach(statuses.keys.sorted(),id:\.self) { Text(statuses[$0]!).tag($0) }
                }
                if app.writable {
                    TextField("回复客户（可选）",text:$reply,axis:.vertical).lineLimit(3...10)
                    Button("保存并发布回复") { Task { await fetch(true) } }.disabled(reply.count>2000)
                }
            }.disabled(!app.writable || !ready || state.busy)
        }
        .adminKeyboardDismissal()
        .navigationTitle("反馈详情").task { await fetch(false) }
    }
    private func fetch(_ save: Bool) async {
        await state.run {
            var params: [String:JSONValue] = ["p_app":.string(app.id),"p_id":.string(ticket.id)]
            if save {
                params["p_revision"] = .number(Double(ticket.revision))
                params["p_reply"] = .string(reply)
                params["p_category"] = .string(ticket.category)
                params["p_status"] = .string(ticket.status)
            }
            let rows: [Ticket] = try await state.api.rpc("admin_feedback",params)
            if let updated = rows.first {
                ticket = updated; ready = true; reply = ""
                if save { state.message = "已保存" }
            } else { ready = false; state.message = "反馈已不存在" }
        }
    }
}

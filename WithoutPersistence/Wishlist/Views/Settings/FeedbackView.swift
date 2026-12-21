import SwiftUI
import PhotosUI
import ImageIO

private struct FeedbackItem: Decodable, Identifiable {
    struct Reply: Decodable { let body, created: String }
    let id, status, body, created: String
    let replies: [Reply]
}

struct FeedbackView: View {
    @Environment(AuthViewModel.self) private var auth
    @Environment(\.dismiss) private var dismiss
    var guest = false
    @State private var items: [FeedbackItem] = []
    @State private var category = "bug"
    @State private var message = ""
    @State private var code = ""
    @State private var lastCode = ""
    @State private var receipt = UUID()
    @State private var requestID = UUID()
    @State private var pendingDeletion: FeedbackItem?
    @State private var privacy = false
    @State private var photo: PhotosPickerItem?
    @State private var jpeg: Data?
    @State private var busy = false
    @State private var notice: LocalizedStringKey?
    @State private var offset = 0
    private var anonymous: Bool { guest || !auth.isCloudAccount }
    private var details: String {
        var info = utsname()
        uname(&info)
        let model = withUnsafeBytes(of: info.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        let bundle = Bundle.main.infoDictionary
        return "\(model) · iOS \(UIDevice.current.systemVersion) · \(bundle?["CFBundleShortVersionString"] as? String ?? "") (\(bundle?["CFBundleVersion"] as? String ?? ""))"
    }

    var body: some View {
        Form {
            Section {
                Picker("分类", selection: $category) {
                    Text("功能异常").tag("bug")
                    Text("账号登录").tag("account")
                    Text("购买与订阅").tag("billing")
                    Text("功能建议").tag("idea")
                    Text("其他").tag("other")
                }
                TextField("请描述问题或建议", text: $message, axis: .vertical).lineLimit(4...10)
                Text("\(message.count)/2000").font(.caption).foregroundStyle(.secondary)
                if let jpeg, let image = UIImage(data: jpeg) {
                    Image(uiImage: image).resizable().scaledToFit().frame(maxHeight: 180)
                    Button("移除截图", role: .destructive) { photo = nil; self.jpeg = nil }
                } else {
                    PhotosPicker(selection: $photo, matching: .images) { Label("添加截图", systemImage: "photo") }
                }
                Text("请遮挡隐私信息。提交时附带以下设备信息。").font(.footnote)
                Text(anonymous ? LocalizedStringKey("不关联云端账号。持查询码者可查看或删除这条反馈。") : LocalizedStringKey("反馈将关联当前云端账号。")).font(.footnote)
                if !anonymous { Text(verbatim: auth.currentEmail).font(.caption) }
                Button("隐私政策") { privacy = true }
                Text(verbatim: details).font(.caption).foregroundStyle(.secondary)
                Button("提交反馈") { Task { await send(submit: true) } }
                    .disabled(message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || message.count > 2000)
            }
            if busy { ProgressView() }
            if let notice { Text(notice) }
            Section("我的反馈") {
                if anonymous {
                    Text("请保存私密查询码，凭码查看回复，勿分享。").font(.footnote)
                    TextField("私密查询码", text: $code).privacySensitive().autocorrectionDisabled().textInputAutocapitalization(.never)
                    Button("复制查询码") {
                        UIPasteboard.general.setItems([["public.utf8-plain-text": code]], options: [
                            .expirationDate: Date().addingTimeInterval(300)
                        ])
                    }.disabled(code.isEmpty)
                }
                Button("查询进度") { Task { await send() } }
                ForEach(items) { item in
                    VStack(alignment: .leading, spacing: 8) {
                        Text(item.status == "resolved" ? LocalizedStringKey("已解决") : item.status == "processing" ? LocalizedStringKey("处理中") : LocalizedStringKey("待处理")).foregroundStyle(.tint)
                        Text(verbatim: String(item.created.prefix(10))).font(.caption)
                        Text(verbatim: item.body)
                        ForEach(item.replies.indices, id: \.self) { i in
                            Divider()
                            Text("客服回复").font(.headline)
                            Text(verbatim: item.replies[i].body)
                        }
                    }.textSelection(.enabled)
                    Button("删除这条反馈", role: .destructive) { pendingDeletion = item }
                        .buttonStyle(.borderless)
                }
                if offset > 0 { Button("上一页") { Task { await send(page: offset-25) } } }
                if items.count == 25 { Button("下一页") { Task { await send(page: offset+25) } } }
            }
            Link("邮件反馈", destination: URL(string:"mailto:jason5101.wu@gmail.com")!)
        }
        .scrollDismissesKeyboard(.interactively)
        .keyboardDoneToolbar()
        .disabled(busy)
        .navigationTitle("问题与建议")
        .toolbar { if guest { ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } } } }
        .sheet(isPresented: $privacy) { PrivacyPolicyView() }
        .alert("删除这条反馈", isPresented: Binding(
            get: { pendingDeletion != nil },
            set: { if !$0 { pendingDeletion = nil } }
        ), presenting: pendingDeletion) { item in
            Button("取消", role: .cancel) {}
            Button("删除", role: .destructive) { Task { await send(deleting: item.id) } }
        } message: { item in
            Text(verbatim: String(item.body.prefix(60)) + "\n" + AppLocalization.text("反馈、截图和回复将一并删除，无法恢复。"))
        }
        .task { if !anonymous { await send() } }
        .onChange(of: code) { _, newCode in
            if newCode != lastCode { items = [] }
        }
        .onChange(of: photo) { _, value in
            guard let value else { return }
            busy = true
            Task {
                defer { busy = false }
                guard let data = try? await value.loadTransferable(type: Data.self),
                      let source = CGImageSourceCreateWithData(data as CFData, nil),
                      let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                        kCGImageSourceCreateThumbnailFromImageAlways: true,
                        kCGImageSourceCreateThumbnailWithTransform: true,
                        kCGImageSourceThumbnailMaxPixelSize: 1440] as CFDictionary),
                      let encoded = [0.78,0.55,0.35].compactMap({ UIImage(cgImage: thumbnail).jpegData(compressionQuality: $0) }).first(where: { $0.count <= 450000 })
                else { photo = nil; notice = "截图处理失败，请换一张"; return }
                jpeg = encoded
            }
        }
    }

    private func send(submit: Bool = false, page: Int = 0, deleting: String? = nil) async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        var args = ["p_offset": String(page)]
        if let deleting { args = ["p_id": deleting] }
        let endpoint = deleting == nil ? "customer_feedback" : "delete_own_feedback"
        var req = URLRequest(url: SupabaseAuthClient.endpoint(path: "/rest/v1/rpc/\(endpoint)"))
        req.httpMethod = "POST"
        req.timeoutInterval = 25
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(SupabaseAuthClient.publishableKey, forHTTPHeaderField: "apikey")
        if anonymous {
            guard let key = submit ? receipt : UUID(uuidString: code.trimmingCharacters(in: .whitespacesAndNewlines)) else {
                items = []; notice = "请检查查询码"; return
            }
            args["p_receipt"] = key.uuidString
        } else {
            let scope = DataOwnership.activeScope
            var activeToken = auth.cloudAccessToken
            if activeToken == nil { activeToken = await auth.refreshCloudAccessToken() }
            guard scope == DataOwnership.activeScope, let token = activeToken else { notice = "反馈服务暂不可用，请重试或使用邮件"; return }
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        if submit {
            args["p_body"] = message
            args["p_category"] = category
            args["p_id"] = requestID.uuidString
            args["p_device"] = details
            args["p_photo"] = jpeg?.base64EncodedString()
        }
        do {
            req.httpBody = try JSONEncoder().encode(args)
            let scope = DataOwnership.activeScope
            var (data, response) = try await URLSession.shared.data(for: req)
            if (response as? HTTPURLResponse)?.statusCode == 401, !anonymous, scope == DataOwnership.activeScope,
               let token = await auth.refreshCloudAccessToken(), scope == DataOwnership.activeScope {
                req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
                (data, response) = try await URLSession.shared.data(for: req)
            }
            guard scope == DataOwnership.activeScope else { dismiss(); return }
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
            if let deleting {
                let removed = try JSONDecoder().decode(Bool.self, from: data)
                items.removeAll { $0.id == deleting }
                if anonymous { code = ""; lastCode = "" }
                notice = removed ? "反馈已删除" : "未找到反馈，请重新查询"
                return
            }
            items = try JSONDecoder().decode([FeedbackItem].self, from: data)
            lastCode = submit ? receipt.uuidString : code
            offset = page
            notice = items.isEmpty ? "暂无反馈" : nil
            if submit {
                if anonymous { code = receipt.uuidString; receipt = UUID() }
                requestID = UUID()
                photo = nil; jpeg = nil; message = ""; notice = "反馈已提交"
            }
        } catch { notice = "反馈服务暂不可用，请重试或使用邮件" }
    }
}

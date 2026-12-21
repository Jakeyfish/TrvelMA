import SwiftUI

struct VariFlightSettingsView: View {
    @Environment(AuthViewModel.self) private var auth

    @Environment(\.dismiss) private var dismiss
    var showClose = false

    @State private var values = SupabaseAuthClient.FlightAutoPreferences(international: 60, domestic: 40, followup: 3)
    @State private var loaded = false
    @State private var busy = false
    @State private var error = false

    var body: some View {
        NavigationStack {
            Form {
                if let service = auth.personalFlights, !auth.isCloudAccount {
                    PersonalFlightSettings(service: service).id(service.scope)
                } else {
                    Section {
                        if auth.canQueryFlights {
                            Label("云端安全查询", systemImage: "lock.shield")
                            Text("云端航班查询由服务器安全代理处理，不会把共享飞友密钥发送到此设备。")
                        } else {
                            Text("在线航班查询仅限云端版。")
                        }
                    }
                }
                if auth.canQueryFlights {
                    if BillingReleaseConfiguration.salesEnabled {
                        Section {
                            NavigationLink { FlightBeanWalletView() } label: {
                                HStack { SilverBeanIcon(); Text("云豆余额") }
                            }
                        }
                    }
                    Section {
                        Group {
                            minutesField("国际航班首查", value: $values.international)
                            minutesField("国内航班首查", value: $values.domestic)
                            minutesField("落地复查", value: $values.followup)
                        }
                        .disabled(!loaded || busy)
                        Button("保存设置") { Task { await update(saving: values) } }
                            .disabled(!loaded || busy || !validMinutes)
                        if error {
                            Text("自动读取设置暂不可用，请重试。")
                                .font(.footnote).foregroundStyle(.secondary)
                            if !loaded { Button("重试") { Task { await update() } } }
                        }
                    } header: {
                        Text("自动读取时间（分钟）")
                    } footer: {
                        Text("首查按计划落地时间提前读取；复查按最新预计落地时间延后读取一次。")
                    }
                }
                Section {
                    Text("查询失败或没有返回航站楼、行李转盘时，请以航空公司或机场信息为准。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            .task(id: "\(auth.currentEmail)-\(auth.canQueryFlights)") {
                values = .init(international: 60, domestic: 40, followup: 3)
                busy = false
                loaded = false
                error = false
                if auth.canQueryFlights { await update() }
            }
            .toolbar {
                if showClose {
                    ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
                }
            }
            .navigationTitle("航班查询设置")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    private var validMinutes: Bool {
        [values.international, values.domestic, values.followup].allSatisfy { (0...360).contains($0) }
    }

    private func minutesField(_ label: LocalizedStringKey, value: Binding<Int>) -> some View {
        LabeledContent {
            TextField(label, value: value, format: .number)
                .keyboardType(.numberPad)
                .multilineTextAlignment(.trailing)
                .frame(maxWidth: 80)
        } label: {
            Text(label)
        }
    }

    private func update(saving valuesToSave: SupabaseAuthClient.FlightAutoPreferences? = nil) async {
        guard let token = auth.cloudAccessToken else { error = true; return }
        let email = auth.currentEmail
        busy = true
        defer { if auth.currentEmail == email { busy = false } }
        do {
            let saved = try await SupabaseAuthClient.flightAutoPreferences(accessToken: token, saving: valuesToSave)
            guard !Task.isCancelled, auth.currentEmail == email else { return }
            values = saved
            loaded = true
            error = false
        } catch {
            guard !Task.isCancelled, auth.currentEmail == email else { return }
            self.error = true
        }
    }
}

extension View {
    func personalFlightConfirmation(_ presented: Binding<Bool>, action: @escaping () -> Void) -> some View {
        alert("使用个人飞友积分？", isPresented: presented) {
            Button("取消", role: .cancel) {}
            Button("查询航班信息", action: action)
        } message: {
            Text("多航段最多请求三次，按飞友规则计费，不扣云豆。")
        }
    }
}

struct PersonalFlightHint: View {
    @Environment(AuthViewModel.self) private var auth
    @State private var showing = false
    var body: some View {
        if auth.canManuallyQueryFlights {
            Text("点刷新查询航班。").font(.footnote).foregroundStyle(.secondary)
        } else if !auth.isCloudAccount {
            Button { showing = true } label: {
                Label("设置个人飞友密钥", systemImage: "key")
            }.buttonStyle(.borderless)
            .sheet(isPresented: $showing) {
                VariFlightSettingsView(showClose: true)
            }
        }
    }
}

private struct PersonalFlightSettings: View {
    @Bindable var service: PersonalFlightService
    @State private var draft = ""
    @State private var testing = false
    @State private var passed = false
    @State private var deleting = false
    @State private var message = ""
    @State private var testTask: Task<Void, Never>?
    private var key: String { draft.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        Section {
            Label("个人飞友密钥", systemImage: "key.fill")
            Text("本地版可自备飞友密钥手动查询，费用由个人飞友账户承担。")
            DisclosureGroup("如何获取、测试和设置密钥？", isExpanded: $guide) {
                Text("① 注册或登录飞友 AI 开放平台，进入控制台。")
                Link("打开飞友 AI 开放平台", destination: URL(string: "https://ai.variflight.com/zh")!)
                Text("② 创建 API Key，复制完整密钥。不要复制网址或登录密码。")
                Text("③ 返回这里粘贴密钥，点“测试连接”。通过后点“保存密钥”。")
                Text("④ 新增行程时填写航班号和出发日期，点“查询航班信息”。")
            }
        }
        Section {
            if service.configured {
                Label("已保存", systemImage: "checkmark.shield")
            }
            SecureField(LocalizedStringKey(service.configured ? "粘贴新密钥以更换" : "粘贴 API Key"), text: $draft)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
                .disabled(testing)
                .onDisappear { testTask?.cancel() }
                .onChange(of: draft) { _, _ in passed = false; message = "" }
            Button { test() } label: {
                HStack {
                    Text("测试连接")
                    if testing { ProgressView() }
                }
            }.disabled(testing || (key.isEmpty && !service.configured))
            if !message.isEmpty { Text(message).font(.footnote).foregroundStyle(.secondary) }
            if !message.isEmpty && !passed {
                Text("请重新复制完整密钥，确认已启用航班查询权限。更换失败时仍保留原密钥。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Button("保存密钥") {
                do {
                    try service.save(key)
                    draft = ""
                    passed = false
                    guide = false
                } catch { message = AppLocalization.text("请检查设备钥匙串。") }
            }.disabled(!passed || key.isEmpty || testing)
        } footer: {
            Text("测试只读取工具列表，不查航班。密钥仅存本机钥匙串，查询时直接发送给飞友。")
        }
        if service.configured {
            Section {
                Toggle("在线航班查询", isOn: Binding(get: { service.enabled }, set: { service.setEnabled($0) })).disabled(testing)
                Toggle("查询前确认消耗积分", isOn: $service.confirm)
                LabeledContent("今日请求", value: String(service.count(month: false)))
                LabeledContent("本月请求", value: String(service.count(month: true)))
                if let date = service.lastRequest { LabeledContent("最近查询", value: date.formatted()) }
            } footer: {
                Text("仅统计本机发出的航班请求，含失败和补查。实际扣费以飞友为准。")
            }
            Section {
                Button("删除密钥", role: .destructive) { deleting = true }
                    .confirmationDialog("删除密钥", isPresented: $deleting) {
                        Button("删除密钥", role: .destructive) {
                            do {
                                try service.remove()
                                draft = ""; passed = false; message = ""; guide = true
                            } catch { message = AppLocalization.text("请检查设备钥匙串。") }
                        }
                    } message: { Text("仅移除本机密钥，已保存的航班资料不受影响。") }
            }.disabled(testing)
        }
    }

    @State private var guide: Bool
    init(service: PersonalFlightService) {
        self.service = service
        _guide = State(initialValue: !service.configured)
    }

    private func test() {
        let candidate = key
        testing = true; passed = false; message = ""
        testTask = Task {
            defer { testing = false }
            do {
                try await service.test(candidate)
                guard !Task.isCancelled, candidate == key else { return }
                passed = true
                message = AppLocalization.text(candidate.isEmpty ? "连接成功" : "连接成功，请保存密钥。")
            } catch is CancellationError { return }
            catch is URLError { message = AppLocalization.text("连接失败，请检查网络后重试。") }
            catch { message = error.localizedDescription }
        }
    }
}

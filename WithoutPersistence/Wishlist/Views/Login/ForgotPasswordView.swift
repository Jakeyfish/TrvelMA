import SwiftUI
import SwiftData

struct ForgotPasswordView: View {
    @Environment(AuthViewModel.self) private var auth
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @AppStorage("auth.accountMode.cloud") private var useCloudAccount = true

    @State private var email = ""
    @State private var newPassword = ""
    @State private var confirmPassword = ""
    @State private var message: String?
    @State private var isError = true
    @State private var verifying = false
    @State private var resetTask: Task<Void, Never>?
    var onLocalReset: (String) -> Void = { _ in }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("邮箱", text: $email)
                        .textContentType(.emailAddress)
                        .keyboardType(.emailAddress)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    if useCloudAccount {
                        Button("发送云端重置邮件") { sendCloudRecovery() }
                    } else {
                        Text("使用 Face ID、Touch ID 或设备密码验证本人后，即可重置此设备上的本地账号密码。")
                            .font(.footnote).foregroundStyle(.secondary)
                        SecureField("新密码（至少 6 位）", text: $newPassword)
                            .textContentType(.newPassword)
                        SecureField("确认新密码", text: $confirmPassword)
                            .textContentType(.newPassword)
                    }
                }

                if let message {
                    Section {
                        Text(message)
                            .font(.footnote)
                            .foregroundStyle(isError ? Color.red : Color.secondary)
                    }
                }

                if !useCloudAccount {
                    Section {
                        Button { resetPassword() } label: {
                            if verifying { ProgressView() } else { Text("验证并重置密码") }
                        }
                        .frame(maxWidth: .infinity, alignment: .center)
                        .disabled(email.isEmpty || newPassword.isEmpty || confirmPassword.isEmpty)
                    }
                }
            }
            .disabled(verifying)
            .interactiveDismissDisabled(verifying)
            .onDisappear { resetTask?.cancel() }
            .keyboardDoneToolbar()
            .navigationTitle("忘记密码")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { resetTask?.cancel(); dismiss() }
                }
            }
        }
    }

    private func resetPassword() {
        guard newPassword == confirmPassword else {
            isError = true
            message = "两次输入的新密码不一致。"
            return
        }
        guard !useCloudAccount, !verifying else { return }
        verifying = true
        message = nil
        resetTask = Task { @MainActor [email, newPassword] in
            defer { verifying = false }
            let error = await auth.resetLocalPassword(email: email, newPassword: newPassword, context: modelContext)
            guard !Task.isCancelled else { return }
            if let error {
                isError = true
                message = error
            } else {
                onLocalReset(email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
                dismiss()
            }
        }
    }

    private func sendCloudRecovery() {
        isError = false
        message = "正在发送重置邮件…"
        Task {
            if let error = await auth.sendCloudPasswordRecovery(email: email) {
                isError = true
                message = error
            } else {
                isError = false
                message = "如果该邮箱已注册，Supabase 会发送密码重置邮件。请按邮件提示完成重置。"
            }
        }
    }
}

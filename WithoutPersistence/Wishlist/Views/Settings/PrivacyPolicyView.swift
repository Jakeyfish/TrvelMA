import SwiftUI

struct PrivacyPolicyView: View {
    @Environment(\.dismiss) private var dismiss

    private let sections: [(title: String, body: String)] = [
        ("政策说明", "本政策说明行程管家在当前版本中如何收集、使用、保存和保护你的信息。若应用功能或数据处理方式发生变化，我们会更新本政策。"),
        ("我们处理的信息", "注册时你可以提供称呼、邮箱和手机号。云端账号密码由 Supabase 验证，登录状态及有效期保存在本机。你录入的行程、客户和备注信息保存在本机应用数据中；选择云端账号后可上传到对应云端账号。"),
        ("信息用途", "这些信息用于创建和验证账号、维持登录状态，以及提供行程记录、搜索、管理和云端备份功能。应用不会将这些信息用于广告画像。"),
        ("数据保存与安全", "应用使用设备本地数据库保存业务资料；选择云端账号时，应用会将客户、旅行社、行程及相关联系方式、地址、停靠点和费用上传到 Supabase 云端账号。云端数据按登录账号隔离。登记设备标识用于设备名额管理。密码由 Supabase 验证，登录令牌保存在系统钥匙串中。请妥善保管设备并设置设备锁屏密码。"),
        ("云端同步", "云端可保存合作方与客户资料、头像、收款方式名称和二维码。请先取得相关人员授权。位置用于填写当前地址和附近地址建议。"),
        ("网络传输与第三方", "Apple 处理付款。我们使用交易标识、商品、订阅状态和云豆记录核对权益及推荐奖励。面容、指纹或设备密码由系统验证，应用只接收验证结果。云端账号验证及业务同步由 Supabase 提供，Brevo 处理验证邮件。"),
        ("航班、导航与通知", "本地版的飞友密钥保存在本机钥匙串，查询时直接发送给飞友。云端手动查询和已开启的自动排程使用航班号、日期和机场信息。地址或位置会按需发给地图服务。开启航班推送会登记设备令牌并通过 Apple 发送通知。可关闭排程、推送和定位权限。"),
        ("保留与删除", "本地资料保留在设备中；云端资料保留在你的 Supabase 账号中。删除设备上的资料不会自动删除云端副本。可在账户菜单发起删除云端账号，验证当前密码并确认后删除账号、关联业务记录与云端附件；删除不可恢复。服务备份与安全日志按相应服务的保留机制处理。删除账号不会自动取消Apple订阅。"),
        ("未成年人", "本应用面向一般用户。未成年人使用本应用前，应取得监护人的同意，并由监护人协助管理个人信息。"),
        ("政策更新", "当应用功能或适用要求发生变化时，我们可能更新本政策。更新版本会在本页面展示，并更新生效日期。"),
        ("问题与建议", "提交反馈是自愿的。Supabase 保存分类、描述、所选截图和回复。App 还会发送机型、系统及应用版本，网页发送平台信息。我们用账号或网络来源的摘要限制频繁提交。管理员的新反馈推送不含正文。邮件反馈由邮件服务商另行处理。"),
        ("反馈与删除", "云端反馈随账号删除。本地和未登录反馈不关联云端账号，服务器仅保存查询码摘要。持码者可查看或删除该条反馈，请勿分享。可在“我的反馈”中删除，或联系支持申请删除。请勿提交密码、验证码或客户资料。"),
        ("反馈保留期限", "截图和设备信息在提交满 30 天后清理。已解决反馈及回复在最后更新满 90 天后清理，所有反馈自提交满 180 天后清理。清理每小时执行。反馈操作日志不含正文，保留 180 天。邮件和服务备份另按相应服务规则处理。"),
        ("联系我们", "如对本政策或个人信息处理有疑问，请联系 jason5101.wu@gmail.com，不要通过邮件发送密码或验证码。")
    ]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    VStack(alignment: .leading, spacing: 8) {
                        Image(systemName: "hand.raised.fill")
                            .font(.system(size: 26, weight: .semibold))
                            .foregroundStyle(Color.accentColor)
                            .frame(width: 54, height: 54)
                            .background(Color.accentColor.opacity(0.1), in: RoundedRectangle(cornerRadius: 16))
                        Text("行程管家隐私政策")
                            .font(.title2.bold())
                        Text("更新日期 2026-12-21")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.bottom, 2)

                    ForEach(Array(sections.enumerated()), id: \.offset) { _, section in
                        VStack(alignment: .leading, spacing: 8) {
                            Text(LocalizedStringKey(section.title))
                                .font(.headline)
                            Text(LocalizedStringKey(section.body))
                                .font(.body)
                                .foregroundStyle(.secondary)
                                .lineSpacing(4)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }

                    Text("本页面为当前应用功能说明；如实际数据处理方式发生变化，请以更新后的政策为准。")
                        .font(.footnote)
                        .foregroundStyle(.tertiary)
                        .padding(.top, 4)
                }
                .padding(20)
                .frame(maxWidth: 680, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .center)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("隐私政策")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("关闭") { dismiss() }
                        .fontWeight(.semibold)
                }
            }
        }
    }
}

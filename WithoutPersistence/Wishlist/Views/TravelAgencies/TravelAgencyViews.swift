import SwiftUI
import SwiftData

struct TravelAgencySelectionView: View {
    @Environment(\.dismiss) private var dismiss
    @Query private var agencies: [TravelAgency]
    @State private var searchText = ""
    let onSelect: (TravelAgency) -> Void
    let intermediaries: Bool

    init(intermediaries: Bool = false, onSelect: @escaping (TravelAgency) -> Void) {
        self.onSelect = onSelect
        self.intermediaries = intermediaries
        let scope = DataOwnership.activeScope
        _agencies = Query(filter: #Predicate { $0.ownerScope == scope })
    }

    private var matchingAgencies: [TravelAgency] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        return agencies.filter { $0.isIntermediary == intermediaries }
            .filter { query.isEmpty || [$0.agencyCode, $0.name, $0.contactPerson, $0.phone, $0.partnerContacts ?? ""].contains { $0.localizedCaseInsensitiveContains(query) } }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    var body: some View {
        NavigationStack {
            List {
                if matchingAgencies.isEmpty {
                    ContentUnavailableView(
                        searchText.isEmpty ? "暂无合作方" : "没有找到合作方",
                        systemImage: searchText.isEmpty ? "building.2" : "magnifyingglass",
                        description: Text(searchText.isEmpty ? "请先在设置中添加合作方。" : "请尝试其他代码或名称。")
                    )
                } else {
                    ForEach(matchingAgencies, id: \.uuid) { agency in
                        Button {
                            onSelect(agency)
                            dismiss()
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "building.2.fill")
                                    .foregroundStyle(Color.accentColor)
                                    .frame(width: 38, height: 38)
                                    .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(agency.name).font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                                    Text(agency.isIntermediary ? (agency.contactPerson.isEmpty ? "中介" : agency.contactPerson) : agency.agencyCode)
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.tertiary)
                            }
                            .padding(.vertical, 3)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .searchable(text: $searchText, prompt: "搜索旅行社代码或名称")
            .navigationTitle(intermediaries ? "选择中介" : "选择旅行社")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
        }
    }
}

struct TravelAgencyListView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Query private var agencies: [TravelAgency]
    @State private var searchText = ""
    @State private var isAddingAgency = false

    init() {
        let scope = DataOwnership.activeScope
        _agencies = Query(filter: #Predicate { $0.ownerScope == scope })
    }

    private var filteredAgencies: [TravelAgency] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        return agencies
            .filter { query.isEmpty || [$0.agencyCode, $0.name, $0.contactPerson, $0.phone, $0.partnerContacts ?? "", $0.officeAddress].contains { $0.localizedCaseInsensitiveContains(query) } }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 12) {
                    HStack(spacing: 10) {
                        Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                        TextField("搜索合作方名称、代码或联系人", text: $searchText)
                            .keyboardDoneToolbar()
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        if !searchText.isEmpty {
                            Button { searchText = "" } label: {
                                Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                            }
                            .accessibilityLabel("清除搜索")
                        }
                    }
                    .padding(.horizontal, 14)
                    .frame(minHeight: 46)
                    .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))

                    LazyVStack(spacing: 10) {
                        ForEach(filteredAgencies, id: \.uuid) { agency in
                            NavigationLink {
                                TravelAgencyBrowseView(agency: agency)
                            } label: {
                                TravelAgencyCard(agency: agency)
                            }
                            .buttonStyle(.plain)
                        }

                        if filteredAgencies.isEmpty {
                            ContentUnavailableView(
                                searchText.isEmpty ? "暂无合作方" : "没有找到合作方",
                                systemImage: searchText.isEmpty ? "building.2" : "magnifyingglass",
                                description: Text(searchText.isEmpty ? "点击右上角加号添加合作方。" : "请尝试其他代码、名称或联系人。")
                            )
                            .padding(.top, 22)
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 28)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Color(.systemGroupedBackground))
            .navigationTitle("合作方")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { isAddingAgency = true } label: {
                        Image(systemName: "plus")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 34, height: 34)
                            .background(Color.accentColor, in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("新增合作方")
                }
            }
            .adaptiveFormPresentation(isPresented: $isAddingAgency) {
                NavigationStack {
                    TravelAgencyEditView(agency: nil)
                }
            }
        }
        .font(.system(size: 15))
    }
}

private struct TravelAgencyCard: View {
    let agency: TravelAgency

    var body: some View {
        HStack(spacing: 13) {
            Image(systemName: agency.isIntermediary ? "person.2.fill" : "building.2.fill")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(Color.accentColor)
                .frame(width: 48, height: 48)
                .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 15, style: .continuous))

            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .firstTextBaseline, spacing: 7) {
                    Text(agency.name).font(.subheadline.weight(.bold)).foregroundStyle(.primary).lineLimit(1)
                    Spacer(minLength: 4)
                    Text(agency.isIntermediary ? "中介" : agency.agencyCode)
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .foregroundStyle(Color.accentColor)
                        .lineLimit(1)
                }
                let methods = PartnerContact.read(agency.partnerContacts, phone: agency.phone)
                if !agency.contactPerson.isEmpty {
                    Label(agency.contactPerson, systemImage: "person").lineLimit(1).font(.footnote).foregroundStyle(.secondary)
                }
                if let item = methods.first(where: \.isDefault) ?? methods.first {
                    HStack(spacing: 5) {
                        Text(LocalizedStringKey(item.type))
                        Text(item.value).lineLimit(1)
                        if methods.count > 1 { Text("+\(methods.count - 1)") }
                    }.font(.footnote).foregroundStyle(.secondary)
                }
            }
            Image(systemName: "chevron.right")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.tertiary)
        }
        .padding(13)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 17, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 17, style: .continuous).stroke(Color.secondary.opacity(0.14), lineWidth: 1))
        .contentShape(RoundedRectangle(cornerRadius: 17, style: .continuous))
    }
}

private struct TravelAgencyBrowseView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    let agency: TravelAgency
    @State private var isEditing = false
    @State private var isConfirmingDelete = false
    @State private var errorMessage: String?

    private func agencyDetailValue(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.subheadline).lineLimit(1).minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    var body: some View {
        List {
            Section {
                HStack(spacing: 14) {
                    Image(systemName: "building.2.fill")
                        .font(.system(size: 24, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                        .frame(width: 64, height: 64)
                        .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 19, style: .continuous))
                    VStack(alignment: .leading, spacing: 5) {
                        Text(agency.name).font(.title3.weight(.bold))
                        Text(agency.isIntermediary ? "中介" : "代码：\(agency.agencyCode)").font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                if !agency.contactPerson.isEmpty { LabeledContent("联系人", value: agency.contactPerson) }
                PartnerContactDetails(raw: agency.partnerContacts, phone: agency.phone)
                LabeledContent(agency.isIntermediary ? "备注" : "办公地址", value: agency.isIntermediary ? (agency.partnerNotes ?? "") : agency.officeAddress)
            }
        }
        .navigationTitle("合作方资料")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button { isEditing = true } label: { Label("编辑", systemImage: "pencil") }
                Button(role: .destructive) { isConfirmingDelete = true } label: {
                    Image(systemName: "trash")
                }
                .accessibilityLabel("删除合作方")
            }
        }
        .adaptiveFormPresentation(isPresented: $isEditing) {
            NavigationStack { TravelAgencyEditView(agency: agency) }
        }
        .confirmationDialog("确定删除该合作方？", isPresented: $isConfirmingDelete, titleVisibility: .visible) {
            Button("删除", role: .destructive) { deleteAgency() }
            Button("取消", role: .cancel) {}
        }
        .alert("提示", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("确定", role: .cancel) { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private func deleteAgency() {
        SupabaseDataSync.recordDeletion(table: "travel_agencies", id: agency.uuid, context: modelContext)
        modelContext.delete(agency)
        do {
            try modelContext.save()
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

private struct TravelAgencyEditView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    private let agency: TravelAgency?
    @State private var partnerKind: String
    @State private var partnerNotes: String
    @State private var agencyCode: String
    @State private var name: String
    @State private var contactPerson: String
    @State private var contacts: [OnlineContactDraft]
    @State private var officeAddress: String
    @State private var errorMessage: String?

    init(agency: TravelAgency?) {
        self.agency = agency
        _partnerKind = State(initialValue: agency?.partnerKind ?? "agency")
        _partnerNotes = State(initialValue: agency?.partnerNotes ?? "")
        _agencyCode = State(initialValue: agency?.agencyCode ?? "")
        _name = State(initialValue: agency?.name ?? "")
        _contactPerson = State(initialValue: agency?.contactPerson ?? "")
        _contacts = State(initialValue: PartnerContact.drafts(agency?.partnerContacts, phone: agency?.phone ?? ""))
        _officeAddress = State(initialValue: agency?.officeAddress ?? "")
    }

    var body: some View {
        Form {
            Section("合作方类型") {
                PartnerKindCards(selection: $partnerKind)
                    .disabled(agency != nil)
                    .listRowInsets(EdgeInsets(top: 8, leading: 10, bottom: 8, trailing: 10))
                    .listRowBackground(Color.clear)
            }
            Section {
                if partnerKind == "agency" {
                    requiredField("旅行社代码", placeholder: "请输入旅行社代码", text: $agencyCode)
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                }
                requiredField(partnerKind == "agency" ? "旅行社名称" : "中介称呼", placeholder: "请输入合作方名称", text: $name)
                    .nativeIMEInput()
            } header: {
                Text("基本信息（* 为必填项）")
            }

            ContactMethodsSection(contacts: $contacts)
            Section("联系信息") {
                TextField("联系人", text: $contactPerson)
                TextField(partnerKind == "agency" ? "办公地址" : "备注", text: partnerKind == "agency" ? $officeAddress : $partnerNotes, axis: .vertical)
                    .lineLimit(2...4)
                    .nativeIMEInput()
            }
        }
        .keyboardDoneToolbar()
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle(agency == nil ? "新增合作方" : "编辑合作方")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("取消") { dismiss() }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("保存") { saveAgency() }
                    .fontWeight(.semibold)
            }
        }
        .alert("无法保存", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("确定", role: .cancel) { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private func requiredField(_ title: String, placeholder: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 3) {
                Text(LocalizedStringKey(title)).foregroundStyle(.primary)
                Text("*").foregroundStyle(.red).accessibilityLabel("必填")
            }
            TextField(LocalizedStringKey(placeholder), text: text)
                .textFieldStyle(.roundedBorder)
        }
        .padding(.vertical, 3)
    }

    private func saveAgency() {
        let code = partnerKind == "agency" ? agencyCode.trimmingCharacters(in: .whitespacesAndNewlines) : (agency?.agencyCode ?? UUID().uuidString.lowercased())
        let agencyName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !code.isEmpty else { errorMessage = "请填写旅行社代码"; return }
        guard !agencyName.isEmpty else { errorMessage = "请填写合作方名称"; return }

        let record: TravelAgency
        if let agency {
            record = agency
        } else {
            record = TravelAgency(agencyCode: code, name: agencyName)
            modelContext.insert(record)
        }
        record.agencyCode = code
        record.name = agencyName
        record.partnerKind = partnerKind
        record.partnerNotes = String(partnerNotes.trimmingCharacters(in: .whitespacesAndNewlines).prefix(512))
        record.contactPerson = contactPerson.trimmingCharacters(in: .whitespacesAndNewlines)
        let savedContacts = PartnerContact.save(contacts)
        record.phone = savedContacts.phone
        record.partnerContacts = savedContacts.json
        record.officeAddress = officeAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        record.updateAt = .now
        do {
            try modelContext.save()
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

struct PartnerKindCards: View {
    @Binding var selection: String
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: 10))
            : AnyLayout(HStackLayout(spacing: 10))
        layout {
            card("agency", "旅行社", "building.2")
            card("intermediary", "中介", "person.2")
        }
        .buttonStyle(.plain)
    }

    private func card(_ value: String, _ title: LocalizedStringKey, _ icon: String) -> some View {
        let selected = selection == value
        let shape = RoundedRectangle(cornerRadius: 15, style: .continuous)
        return Button {
            selection = value
        } label: {
            HStack(spacing: 7) {
                Image(systemName: icon)
                    .font(.title3)
                    .foregroundStyle(selected ? Color.accentColor : Color.secondary)
                    .accessibilityHidden(true)
                Text(title).font(.body.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
                if selected {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(Color.accentColor)
                        .accessibilityHidden(true)
                }
            }
            .padding(8)
            .frame(maxWidth: .infinity, minHeight: 60)
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: shape)
            .overlay(shape.fill(Color.accentColor.opacity(selected ? 0.09 : 0)))
            .overlay(shape.strokeBorder(selected ? Color.accentColor : Color.secondary.opacity(0.3),
                                        lineWidth: selected ? 1.5 : 1))
            .contentShape(shape)
        }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct PartnerContact: Codable, Hashable {
    var type: String
    var value: String
    var isDefault: Bool

    static func read(_ raw: String?, phone: String) -> [Self] {
        let rows = (try? JSONDecoder().decode([Self].self, from: Data((raw ?? "").utf8))) ?? []
        if !rows.isEmpty || phone.isEmpty { return rows }
        return [Self(type: "电话", value: phone, isDefault: true)]
    }

    static func drafts(_ raw: String?, phone: String) -> [OnlineContactDraft] {
        let rows = read(raw, phone: phone)
        return rows.isEmpty ? [OnlineContactDraft(isDefault: true)] :
            rows.map { OnlineContactDraft(type: $0.type, value: $0.value, isDefault: $0.isDefault) }
    }

    static func save(_ drafts: [OnlineContactDraft]) -> (phone: String, json: String) {
        var rows = drafts.compactMap { draft -> Self? in
            let value = draft.value.trimmingCharacters(in: .whitespacesAndNewlines)
            return value.isEmpty ? nil : Self(type: draft.type, value: value, isDefault: draft.isDefault)
        }
        if !rows.isEmpty && !rows.contains(where: \.isDefault) { rows[0].isDefault = true }
        let phones = rows.filter { $0.type == "电话" }
        let phone = (phones.first(where: \.isDefault) ?? phones.first)?.value ?? ""
        return (phone, String(decoding: (try? JSONEncoder().encode(rows)) ?? Data("[]".utf8), as: UTF8.self))
    }
}

struct PartnerContactDetails: View {
    let raw: String?
    let phone: String
    var body: some View {
        let rows = PartnerContact.read(raw, phone: phone)
        ForEach(rows.indices, id: \.self) { index in
            let item = rows[index]
            LabeledContent {
                if item.type == "电话", let url = URL(string: "tel:" + item.value.filter({ $0.isNumber || $0 == "+" })) {
                    Link(item.value, destination: url)
                } else {
                    Text(item.value).textSelection(.enabled)
                }
            } label: {
                HStack {
                    Text(LocalizedStringKey(item.type))
                    if item.isDefault { Text("默认").font(.caption).foregroundStyle(Color.accentColor) }
                }
            }
        }
    }
}

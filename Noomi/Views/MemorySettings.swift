import SwiftUI

struct MemorySettings: View {
    let model: AppModel
    @State private var editing: Memory?
    @State private var clearing = false

    private var memory: MemoryStore { model.memory }

    var body: some View {
        @Bindable var settings = model.settings
        Form {
            Section {
                Toggle("记住聊天里的事", isOn: $settings.prefs.usesMemory)
                LabeledContent("已用", value: "\(memory.size) / \(MemoryStore.limit) 字")
                if memory.canRestore {
                    LabeledContent("快写满时自动整理过") {
                        Button("还原到整理之前") { memory.restore() }
                    }
                }
                Button("添加记忆", systemImage: "plus") { editing = Memory(id: "", type: .profile, text: "") }
            } header: {
                Text("记忆")
            } footer: {
                Text("她会在聊天时自己记下以后用得上的事，换会话、换模型都还记得。也可以直接说“记住……”“忘掉……”。关闭后不再记录，也不会用到已有的记忆。记忆保存在这台 Mac 上，聊天时会随请求发给你选择的模型服务。")
            }

            ForEach(Memory.Kind.allCases, id: \.self) { kind in
                let entries = memory.entries.filter { $0.type == kind }
                if !entries.isEmpty {
                    Section(kind.title) {
                        ForEach(entries) { row($0) }
                    }
                }
            }

            if memory.entries.isEmpty {
                Section { Text("还没有记忆。").foregroundStyle(.secondary) }
            } else {
                Section {
                    Button("全部清空", role: .destructive) { clearing = true }
                } footer: {
                    Text("删除记忆不会删除聊天记录。")
                }
            }

            Section {
                Picker("对话上下文", selection: $settings.prefs.contextSize) {
                    ForEach(ContextBudget.allCases, id: \.self) { Text($0.title).tag($0) }
                }
            } header: {
                Text("长对话")
            } footer: {
                Text("对话超过这个长度时，较早的部分会在后台压缩成摘要，聊天记录不受影响。越长记得越细，每次用掉的额度也越多；压缩本身也会用少量额度。")
            }
        }
        .formStyle(.grouped)
        .onAppear { memory.dropExpired() }
        .sheet(item: $editing) { MemoryEditor(memory: memory, entry: $0) }
        .confirmationDialog("清空全部记忆？", isPresented: $clearing) {
            Button("清空", role: .destructive) { memory.clear() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("清空后无法恢复。")
        }
    }

    private func row(_ entry: Memory) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.text).textSelection(.enabled)
                Text(detail(entry)).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button("编辑") { editing = entry }
            Button("删除", systemImage: "trash", role: .destructive) { memory.delete(entry.id) }
                .labelStyle(.iconOnly)
                .help("删除")
        }
    }

    private func detail(_ entry: Memory) -> String {
        var parts = ["\(entry.updatedAt.formatted(date: .abbreviated, time: .omitted)) 更新"]
        if let until = entry.until { parts.append("到 \(until) 为止") }
        if entry.edited { parts.append("手动编辑") }
        return parts.joined(separator: " · ")
    }
}

/// One memory, new or changed.
private struct MemoryEditor: View {
    let memory: MemoryStore
    @State var entry: Memory
    @State private var expires: Bool
    @State private var date: Date
    @State private var problem: String?
    @Environment(\.dismiss) private var dismiss

    init(memory: MemoryStore, entry: Memory) {
        self.memory = memory
        _entry = State(initialValue: entry)
        _expires = State(initialValue: entry.until != nil)
        _date = State(initialValue: entry.until.flatMap(MemoryStore.date) ?? Date())
    }

    private var text: String {
        entry.text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Picker("类型", selection: $entry.type) {
                    ForEach(Memory.Kind.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                TextField("内容", text: $entry.text, prompt: Text("不吃香菜"), axis: .vertical)
                    .lineLimit(2...4)
                if entry.type == .event {
                    Toggle("到期后忘掉", isOn: $expires)
                    if expires {
                        DatePicker("最后一天", selection: $date, in: Calendar.current.startOfDay(for: Date())...,
                                   displayedComponents: .date)
                    }
                }
                if let problem {
                    Text(problem).font(.footnote).foregroundStyle(.red)
                }
            }
            .formStyle(.grouped)
            HStack {
                Spacer()
                Button("取消", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("保存", action: save)
                    .keyboardShortcut(.defaultAction)
                    .disabled(text.isEmpty)
            }
            .padding()
        }
        .frame(width: 440, height: 320)
    }

    private func save() {
        guard text.count <= MemoryStore.entryLimit else {
            problem = "一条最多 \(MemoryStore.entryLimit) 字，现在是 \(text.count) 字。"
            return
        }
        var ready = entry
        ready.text = text
        ready.until = entry.type == .event && expires ? MemoryStore.day(date) : nil
        if memory.write(ready) { dismiss() } else { problem = "记忆已满，先删掉一些吧。" }
    }
}

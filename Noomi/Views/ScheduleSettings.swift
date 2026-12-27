import SwiftUI

struct ScheduleSettings: View {
    let model: AppModel
    @State private var editing: ScheduledTask?

    private var scheduler: Scheduler { model.scheduler }

    var body: some View {
        Form {
            Section {
                if scheduler.open.isEmpty {
                    Text("还没有提醒。").foregroundStyle(.secondary)
                }
                ForEach(scheduler.open) { openRow($0) }
                Button("新建提醒", systemImage: "plus") {
                    editing = ScheduledTask(next: Date().addingTimeInterval(3600))
                }
            } header: {
                Text("提醒")
            } footer: {
                Text("也可以直接对她说“明天上午 10 点提醒我发邮件给 Tom”，或输入 /task 加上同样的话。免打扰时段（在“主动聊天”里设置）只显示不出声。Noomi 关闭或 Mac 睡眠时不会提醒，恢复后会问你是否还需要。")
            }

            if !scheduler.closed.isEmpty {
                Section {
                    ForEach(scheduler.closed) { closedRow($0) }
                    Button("全部清除", role: .destructive) { scheduler.clearClosed() }
                } header: {
                    Text("已结束")
                } footer: {
                    Text("保留 30 天后自动清除。")
                }
            }
        }
        .formStyle(.grouped)
        .sheet(item: $editing) { TaskEditor(scheduler: scheduler, task: $0) }
    }

    private func openRow(_ task: ScheduledTask) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(task.title)
                Text(detail(task)).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Toggle("启用", isOn: Binding(get: { task.state == .waiting }, set: { scheduler.setEnabled(task.id, $0) }))
                .labelsHidden()
                .controlSize(.small)
            Button("编辑") { editing = task }
            deleteButton(task)
        }
    }

    private func closedRow(_ task: ScheduledTask) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(task.title)
                Text("\(ScheduledTask.short(task.next)) · \(task.state == .missed ? "已错过" : "已完成")")
                    .font(.caption)
                    .foregroundStyle(task.state == .missed ? .orange : .secondary)
            }
            Spacer()
            if task.state == .missed {
                Button("现在执行") { scheduler.run(task.id) }
            }
            Button("重新设置") { editing = task }
            deleteButton(task)
        }
    }

    private func deleteButton(_ task: ScheduledTask) -> some View {
        Button("删除", systemImage: "trash", role: .destructive) { scheduler.delete(task.id) }
            .labelStyle(.iconOnly)
            .help("删除")
    }

    private func detail(_ task: ScheduledTask) -> String {
        if task.state == .off { return "\(task.schedule) · 已停用" }
        return task.rule == .once ? task.schedule : "\(task.schedule) · 下次 \(ScheduledTask.short(task.next))"
    }
}

/// One reminder, new or changed.
private struct TaskEditor: View {
    let scheduler: Scheduler
    @State var task: ScheduledTask
    @State private var date: Date
    @State private var problem: String?
    @Environment(\.dismiss) private var dismiss

    init(scheduler: Scheduler, task: ScheduledTask) {
        self.scheduler = scheduler
        _task = State(initialValue: task)
        _date = State(initialValue: task.next)
    }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                TextField("提醒内容", text: $task.title, prompt: Text("给 Tom 发邮件"))
                Picker("重复", selection: $task.rule) {
                    ForEach(ScheduledTask.Repeat.allCases) { Text($0.title).tag($0) }
                }
                switch task.rule {
                case .once:
                    DatePicker("时间", selection: $date)
                case .daily, .weekdays:
                    DatePicker("时间", selection: $date, displayedComponents: .hourAndMinute)
                case .weekly:
                    DatePicker("时间", selection: $date, displayedComponents: .hourAndMinute)
                    LabeledContent("星期") {
                        HStack(spacing: 4) {
                            ForEach(1...7, id: \.self) { day in
                                Toggle(String(Array("一二三四五六日")[day - 1]), isOn: chosen(day))
                                    .toggleStyle(.button)
                            }
                        }
                    }
                case .interval:
                    Stepper("每 \(Pomodoro.duration(task.minutes))", value: $task.minutes,
                            in: ScheduledTask.shortest...1440, step: ScheduledTask.shortest)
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
                    .disabled(task.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                              || (task.rule == .weekly && task.days.isEmpty))
            }
            .padding()
        }
        .frame(width: 440, height: 320)
    }

    private func chosen(_ day: Int) -> Binding<Bool> {
        Binding(get: { task.days.contains(day) }, set: { on in
            task.days = (task.days.filter { $0 != day } + (on ? [day] : [])).sorted()
        })
    }

    private func save() {
        var ready = task
        ready.title = task.title.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            try ready.begin(at: start)
            try scheduler.put(ready)
            dismiss()
        } catch {
            problem = error.localizedDescription
        }
    }

    /// Only the time of day counts for the rules that go by the clock, so they may start today.
    private var start: Date? {
        switch task.rule {
        case .once:
            // The picker keeps the seconds it started with.
            return Calendar.current.dateInterval(of: .minute, for: date)?.start ?? date
        case .interval:
            return nil
        case .daily, .weekdays, .weekly:
            let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
            return Calendar.current.date(bySettingHour: parts.hour ?? 9, minute: parts.minute ?? 0, second: 0, of: Date())
        }
    }
}

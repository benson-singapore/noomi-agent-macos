import Charts
import SwiftUI

struct PomodoroSettings: View {
    let model: AppModel

    var body: some View {
        @Bindable var settings = model.settings
        Form {
            Section {
                stepper("专注", value: $settings.prefs.pomodoroFocus, range: 1...180, unit: "分钟")
                stepper("短休息", value: $settings.prefs.pomodoroShort, range: 1...60, unit: "分钟")
                stepper("长休息", value: $settings.prefs.pomodoroLong, range: 1...90, unit: "分钟")
                stepper("每隔几次专注进入长休息", value: $settings.prefs.pomodoroEvery, range: 2...12, unit: "次")
            } header: {
                Text("计时")
            } footer: {
                Text("每一轮结束都会停下来等你：灵动岛右侧的暂停键会变成“休息”或“专注”按钮，点一下才开始下一轮；也可以直接对她说“开始休息”“好”。")
            }

            statistics

            Section {
                Toggle("用她的声音提醒（顶部灵动岛）", isOn: $settings.prefs.pomodoroVoice)
                Toggle("系统通知", isOn: $settings.prefs.pomodoroNotify)
                Toggle("到点先响一声提示音", isOn: $settings.prefs.pomodoroSound)
                Toggle("计时时在灵动岛显示倒计时", isOn: $settings.prefs.pomodoroIsland)
            } header: {
                Text("提醒")
            } footer: {
                Text("到点时灵动岛亮起“该休息了 / 该专注了”，她会直接念出来；同时发一条系统通知。第一次开始计时时 macOS 会询问是否允许通知。")
            }

            Section {
                HStack {
                    Button("开始专注") { model.pomodoro.start() }
                        .disabled(model.pomodoro.isActive)
                    Button("停止") { model.pomodoro.stop() }
                        .disabled(!model.pomodoro.isActive)
                    Spacer()
                    Text("今天完成 \(model.pomodoro.todayCount) 个")
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text("试一试")
            } footer: {
                Text("也可以直接和她说：“开始番茄钟”“专注 45 分钟写周报”“暂停”“继续”“还剩多久”“休息 10 分钟”“跳过休息”“停止番茄钟”“把专注时间改成 30 分钟”。这些话由 App 自己听懂，不会发给模型，也不花额度。")
            }
        }
        .formStyle(.grouped)
    }

    // MARK: Last seven days

    @ViewBuilder private var statistics: some View {
        let days = model.pomodoro.lastDays()
        let total = days.reduce(0) { $0 + $1.minutes }
        let rounds = days.reduce(0) { $0 + $1.rounds }
        let best = days.max { $0.minutes < $1.minutes }
        Section {
            if total == 0 {
                Text("最近 7 天还没有专注记录。开始一个番茄，这里就会长出柱子。")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 90)
            } else {
                Chart(days) { day in
                    BarMark(x: .value("日期", day.date, unit: .day), y: .value("分钟", day.minutes), width: .ratio(0.55))
                        .foregroundStyle(Calendar.current.isDateInToday(day.date) ? Color.red.gradient : Color.red.opacity(0.55).gradient)
                        .clipShape(.rect(cornerRadius: 5))
                        .annotation(position: .top, spacing: 3) {
                            if day.minutes > 0 {
                                Text("\(day.minutes)′").font(.caption2).foregroundStyle(.secondary)
                            }
                        }
                }
                .chartXAxis {
                    AxisMarks(values: .stride(by: .day)) { value in
                        AxisValueLabel(format: .dateTime.weekday(.abbreviated).locale(Locale(identifier: "zh_CN")))
                    }
                }
                .chartYAxis { AxisMarks(position: .leading) }
                .frame(height: 150)
                .padding(.top, 14)
                HStack {
                    summary("合计", Pomodoro.duration(total))
                    Divider()
                    summary("完成番茄", "\(rounds) 个")
                    Divider()
                    summary("日均", Pomodoro.duration(total / 7))
                    if let best, best.minutes > 0 {
                        Divider()
                        summary("最专注", best.date.formatted(.dateTime.weekday(.wide).locale(Locale(identifier: "zh_CN"))))
                    }
                }
                .frame(height: 38)
                let tasks = model.pomodoro.topTasks()
                if !tasks.isEmpty {
                    Text("专注最多的事：" + tasks.map { "\($0.task) \(Pomodoro.duration($0.minutes))" }.joined(separator: "、"))
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
        } header: {
            Text("最近 7 天")
        } footer: {
            Text("每一轮结束时她都会把专注的时间告诉模型。问她“我最近学习得怎么样”“这周专注了多久”，她会拿这些数据来回答。中途停止或提前结束的专注，满 5 分钟也会按实际时间计入。")
        }
    }

    private func summary(_ title: String, _ value: String) -> some View {
        VStack(spacing: 2) {
            Text(value).font(.system(.callout, design: .rounded, weight: .semibold))
            Text(title).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }

    private func stepper(_ title: String, value: Binding<Double>, range: ClosedRange<Int>, unit: String) -> some View {
        LabeledContent(title) {
            HStack(spacing: 4) {
                Text("\(Int(value.wrappedValue)) \(unit)").monospacedDigit()
                Stepper("", value: Binding(get: { Int(value.wrappedValue) }, set: { value.wrappedValue = Double($0) }), in: range)
                    .labelsHidden()
            }
        }
    }
}

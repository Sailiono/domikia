import SwiftUI

private struct SafeActionOption: Identifiable {
    let key: String
    let resourceId: String
    let actionId: String
    let paramsJson: String
    let label: String
    var id: String { key }
}

private struct CondOption: Identifiable {
    let kind: String
    let value: Double
    let label: String
    var id: String { kind }
}

private let safeActionOptions: [SafeActionOption] = [
    SafeActionOption(key: "prepare_on", resourceId: "vehicle.primary", actionId: "prepare_on", paramsJson: "{}", label: "一键备车"),
    SafeActionOption(key: "ac_on_24", resourceId: "vehicle.primary", actionId: "ac_on", paramsJson: "{\"tempC\":24}", label: "空调 24°C"),
    SafeActionOption(key: "rapid_cool", resourceId: "vehicle.primary", actionId: "ac_rapid_cool", paramsJson: "{\"enabled\":true}", label: "极速制冷"),
    SafeActionOption(key: "rapid_heat", resourceId: "vehicle.primary", actionId: "ac_rapid_heat", paramsJson: "{\"enabled\":true}", label: "极速制热"),
    SafeActionOption(key: "defrost", resourceId: "vehicle.primary", actionId: "defrost_set", paramsJson: "{\"enabled\":true}", label: "前窗除霜"),
    SafeActionOption(key: "sentry_on", resourceId: "vehicle.primary", actionId: "sentry_on", paramsJson: "{}", label: "开启哨兵"),
    SafeActionOption(key: "chg_valley", resourceId: "charger.primary", actionId: "set_mode", paramsJson: "{\"mode\":\"谷电定时(22:00)\"}", label: "切谷电定时"),
    SafeActionOption(key: "chg_start", resourceId: "charger.primary", actionId: "start", paramsJson: "{}", label: "启动家充"),
    SafeActionOption(key: "chg_stop", resourceId: "charger.primary", actionId: "stop", paramsJson: "{}", label: "停止充电"),
    SafeActionOption(key: "ent_daily", resourceId: "room.entertainment", actionId: "mode_select", paramsJson: "{\"mode\":\"daily\"}", label: "娱乐室日常灯"),
    SafeActionOption(key: "ent_cinema", resourceId: "room.entertainment", actionId: "scene_cinema", paramsJson: "{}", label: "观影电竞场景"),
]

private let conditionOptions: [CondOption] = [
    CondOption(kind: "at_home", value: 0, label: "停泊家中"),
    CondOption(kind: "away_from_home", value: 0, label: "车辆离家"),
    CondOption(kind: "locked", value: 0, label: "已落锁"),
    CondOption(kind: "plugged", value: 0, label: "已插枪"),
    CondOption(kind: "in_valley", value: 0, label: "谷电时段"),
    CondOption(kind: "evening_window", value: 0, label: "18:00–23:30"),
    CondOption(kind: "outside_temp_below", value: 8, label: "车外 ≤ 8°C"),
    CondOption(kind: "cabin_temp_above", value: 36, label: "座舱 ≥ 36°C"),
    CondOption(kind: "soc_below", value: 85, label: "电量 < 85%"),
]

struct AutomationTabView: View {
    @Environment(DomikiaStore.self) private var store

    let palette: ThemePalette
    let isWideLayout: Bool

    @State private var editorPresented = false
    @State private var editorIsNew = false
    @State private var editId = ""
    @State private var editName = ""
    @State private var editDesc = ""
    @State private var editCategory = "linkage"
    @State private var editEnabled = false
    @State private var editTrigKind = "schedule"
    @State private var editTrigTime = "07:40"
    @State private var editTrigZone = "away"
    @State private var editTrigTemp: Double = 8
    @State private var editTrigSoc: Double = 30
    @State private var editCooldown = 1800
    @State private var editCondKinds: [String] = []
    @State private var editActionKeys: [String] = ["prepare_on"]
    @State private var editorHasUnsupportedFields = false
    @State private var originalRule: AutomationRule? = nil
    @State private var initializedEditor = false

    private func resetEditorForCurrentMode() {
        editorPresented = false
        if let first = store.automations.first {
            loadRuleIntoEditor(first, openSheet: false)
            initializedEditor = true
            return
        }
        editorIsNew = true
        editId = ""
        editName = ""
        editDesc = ""
        editCategory = "linkage"
        editEnabled = false
        editTrigKind = "schedule"
        editTrigTime = "07:40"
        editTrigZone = "away"
        editTrigTemp = 8
        editTrigSoc = 30
        editCooldown = 1800
        editCondKinds = []
        editActionKeys = ["prepare_on"]
        editorHasUnsupportedFields = false
        originalRule = nil
        initializedEditor = false
    }

    private func startNewRule() {
        editorIsNew = true
        editId = ""
        editName = "自定义智能联动"
        editDesc = "自定义触发条件与车家安全动作"
        editCategory = "linkage"
        editEnabled = false
        editTrigKind = "schedule"
        editTrigTime = "08:00"
        editTrigZone = "home"
        editTrigTemp = 8
        editTrigSoc = 30
        editCooldown = 1800
        editCondKinds = ["at_home"]
        editActionKeys = ["prepare_on"]
        editorHasUnsupportedFields = false
        originalRule = nil
        if !isWideLayout { editorPresented = true }
    }

    private func loadRuleIntoEditor(_ r: AutomationRule, openSheet: Bool) {
        editorIsNew = false
        editId = r.id
        editName = r.name
        editDesc = r.description
        editCategory = r.category.isEmpty ? "linkage" : r.category
        editEnabled = r.enabled
        editTrigKind = r.trigger.kind.isEmpty ? "manual" : r.trigger.kind
        editTrigTime = r.trigger.timeHhmm.isEmpty ? "07:40" : r.trigger.timeHhmm
        editTrigZone = r.trigger.zone == "home" ? "home" : "away"
        editTrigTemp = r.trigger.thresholdC != 0 ? r.trigger.thresholdC : (editTrigKind == "temp_above" ? 36 : 8)
        editTrigSoc = r.trigger.socPct > 0 ? r.trigger.socPct : 30
        editCooldown = r.cooldownSec > 0 ? r.cooldownSec : 1800
        originalRule = r
        let supportedTrigKinds = ["schedule", "tou_valley", "geofence", "temp_below", "temp_above", "charger_plugged", "vehicle_soc_below", "manual"]
        var unsupported = !supportedTrigKinds.contains(editTrigKind)
        for cond in r.conditions where !conditionOptions.contains(where: { $0.kind == cond.kind }) {
            unsupported = true
        }
        editCondKinds = r.conditions.map(\.kind)

        var aKeys: [String] = []
        for act in r.actions {
            if let opt = safeActionOptions.first(where: { $0.resourceId == act.resourceId && $0.actionId == act.actionId }) {
                aKeys.append(opt.key)
            } else {
                unsupported = true
            }
        }
        if r.actions.isEmpty {
            unsupported = true
        }
        editorHasUnsupportedFields = unsupported
        editActionKeys = aKeys
        if openSheet { editorPresented = true }
    }

    private func buildRuleFromEditor() -> AutomationRule {
        var r = AutomationRule()
        r.id = editId
        r.name = editName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "自定义规则"
            : editName.trimmingCharacters(in: .whitespacesAndNewlines)
        r.description = editDesc.trimmingCharacters(in: .whitespacesAndNewlines)
        r.category = editCategory
        r.enabled = editEnabled
        r.cooldownSec = editCooldown

        var t = AutomationTrigger()
        t.kind = editTrigKind
        t.timeHhmm = editTrigTime
        if editTrigKind == "schedule" {
            if !editorIsNew, let orig = originalRule, orig.trigger.kind == "schedule" {
                t.weekdays = orig.trigger.weekdays
            } else {
                t.weekdays = [1, 2, 3, 4, 5]
            }
        }
        t.zone = editTrigZone
        t.thresholdC = editTrigTemp
        t.socPct = editTrigSoc
        r.trigger = t

        r.conditions = editCondKinds.compactMap { kind in
            guard let opt = conditionOptions.first(where: { $0.kind == kind }) else { return nil }
            let preservedValue = (!editorIsNew ? originalRule?.conditions.first(where: { $0.kind == kind })?.value : nil) ?? opt.value
            return AutomationCondition(kind: kind, value: preservedValue)
        }
        var usedOrigIndices: Set<Int> = []
        r.actions = editActionKeys.compactMap { key in
            guard let opt = safeActionOptions.first(where: { $0.key == key }) else { return nil }
            var matchedOrig: AutomationAction?
            if !editorIsNew, let orig = originalRule {
                for (idx, act) in orig.actions.enumerated() where !usedOrigIndices.contains(idx) {
                    if act.resourceId == opt.resourceId && act.actionId == opt.actionId {
                        matchedOrig = act
                        usedOrigIndices.insert(idx)
                        break
                    }
                }
            }
            let paramsJson = (matchedOrig?.paramsJson.isEmpty == false ? matchedOrig?.paramsJson : nil) ?? opt.paramsJson
            let label = (matchedOrig?.label.isEmpty == false ? matchedOrig?.label : nil) ?? opt.label
            return AutomationAction(resourceId: opt.resourceId, actionId: opt.actionId, paramsJson: paramsJson, label: label)
        }
        return r
    }

    private func toggleCondKind(_ kind: String) {
        if let idx = editCondKinds.firstIndex(of: kind) {
            editCondKinds.remove(at: idx)
        } else if editCondKinds.count < 4 {
            editCondKinds.append(kind)
        }
    }

    private func toggleActionKey(_ key: String) {
        if let idx = editActionKeys.firstIndex(of: key) {
            if editActionKeys.count > 1 {
                editActionKeys.remove(at: idx)
            }
        } else if editActionKeys.count < 4 {
            editActionKeys.append(key)
        }
    }

    private func triggerText(_ t: AutomationTrigger) -> String {
        switch t.kind {
        case "schedule": return "定时 \(t.timeHhmm)"
        case "tou_valley": return "22:00 转谷电"
        case "geofence": return t.zone == "home" ? "定位回到家中" : "定位离开家中"
        case "temp_below": return "车外 ≤ \(safeRoundedInt(t.thresholdC))°C"
        case "temp_above": return "座舱 ≥ \(safeRoundedInt(t.thresholdC))°C"
        case "charger_plugged": return "检测到插枪"
        case "vehicle_soc_below": return "电量 ≤ \(safeRoundedInt(t.socPct))%"
        default: return "仅手动触发"
        }
    }

    private func conditionsSummary(_ conds: [AutomationCondition]) -> String {
        guard !conds.isEmpty else { return "无附加条件" }
        return conds.map { c in
            conditionOptions.first(where: { $0.kind == c.kind })?.label ?? c.kind
        }.joined(separator: " & ")
    }

    private func actionsSummary(_ acts: [AutomationAction]) -> String {
        acts.map { $0.label.isEmpty ? $0.actionId : $0.label }.joined(separator: " + ")
    }

    private func triggerSymbol(_ kind: String) -> String {
        switch kind {
        case "schedule": return "clock.fill"
        case "tou_valley", "charger_plugged": return "bolt.fill"
        case "geofence": return "location.north.fill"
        case "temp_below": return "snowflake"
        case "temp_above": return "flame.fill"
        default: return "wand.and.stars"
        }
    }

    private func formatTs(_ ts: Int) -> String {
        guard ts > 0 else { return "尚未执行" }
        let d = Date(timeIntervalSince1970: TimeInterval(ts))
        let c = Calendar.current.dateComponents([.hour, .minute], from: d)
        return String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0)
    }

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 12) {
                if isWideLayout {
                    HStack(alignment: .top, spacing: 18) {
                        VStack(spacing: 12) {
                            quickScenesRow
                            rulesHeaderRow
                            ForEach(store.automations) { rule in
                                ruleCard(rule)
                            }
                        }
                        .frame(maxWidth: .infinity)

                        VStack(spacing: 12) {
                            ruleBuilderCard(isModal: false)
                            runsCard
                        }
                        .frame(maxWidth: .infinity)
                    }
                } else {
                    quickScenesRow
                    rulesHeaderRow
                    ForEach(store.automations) { rule in
                        ruleCard(rule)
                    }
                    runsCard
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 58)
            .padding(.bottom, 28)
        }
        .onAppear {
            if !initializedEditor, let first = store.automations.first {
                loadRuleIntoEditor(first, openSheet: false)
                initializedEditor = true
            }
        }
        .onChange(of: store.demoMode) { _, _ in
            resetEditorForCurrentMode()
        }
        .onChange(of: store.isPaired) { _, _ in
            resetEditorForCurrentMode()
        }
        .onChange(of: store.automations.map(\.id)) { _, ids in
            if !editorIsNew, !editId.isEmpty, !ids.contains(editId) {
                resetEditorForCurrentMode()
            }
        }
        .sheet(isPresented: $editorPresented) {
            NavigationStack {
                ScrollView(showsIndicators: false) {
                    ruleBuilderCard(isModal: true)
                        .padding(16)
                }
                .background(palette.bg)
                .navigationTitle(editorIsNew ? "新建自动化编排" : "编辑自动化规则")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("收起") { editorPresented = false }
                    }
                }
            }
            .presentationDetents([.large])
        }
    }

    private var quickScenesRow: some View {
        VStack(spacing: 8) {
            HStack {
                Text("一键场景速联")
                    .font(.system(size: 13.5, weight: .bold))
                    .foregroundStyle(palette.inkPrimary)
                Spacer()
                Text(
                    store.snapshot.vehicle.hasOutsideTemp
                        ? String(format: "车外 %.1f°C · %@", store.snapshot.vehicle.outsideTempC, store.snapshot.vehicle.home ? "在家" : "外出")
                        : "车家联动就绪"
                )
                .font(.system(size: 11))
                .foregroundStyle(palette.inkSecondary)
            }

            HStack(spacing: 8) {
                scenePill("冬季备车", systemImage: "thermometer.medium", color: palette.accent, ruleId: "preset_winter_commute")
                scenePill("谷电补能", systemImage: "bolt.fill", color: palette.teal, ruleId: "preset_valley_charge")
                scenePill("离家哨兵", systemImage: "lock.shield.fill", color: palette.amber, ruleId: "preset_away_sentry")
                scenePill("到家迎宾", systemImage: "house.fill", color: palette.teal, ruleId: "preset_home_welcome")
            }
        }
        .padding(14)
        .domikiaCard(palette, radius: 20)
    }

    private func scenePill(_ label: String, systemImage: String, color: Color, ruleId: String) -> some View {
        let matched = store.automations.first(where: { $0.id == ruleId })
        return Button {
            guard let rule = matched else { return }
            HapticEngine.trigger(.tick)
            loadRuleIntoEditor(rule, openSheet: false)
            Task { await store.runAutomationRule(rule, dryRun: false) }
        } label: {
            VStack(spacing: 5) {
                Image(systemName: systemImage)
                    .font(.system(size: 16))
                    .foregroundStyle(color)
                    .frame(width: 36, height: 36)
                    .background(Circle().fill(palette.glassInnerPillBg))

                Text(label)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(palette.inkPrimary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
            .domikiaInnerPill(palette, radius: 14)
        }
        .buttonStyle(.plain)
        .disabled(matched == nil)
        .opacity(matched == nil ? 0.45 : 1.0)
    }

    private var rulesHeaderRow: some View {
        HStack {
            Text("全部规则 (\(store.automations.count))")
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(palette.inkPrimary)
            Spacer()
            Button("+ 新建") {
                startNewRule()
            }
            .buttonStyle(.glassProminent)
            .tint(palette.accent)
            .controlSize(.small)
        }
        .padding(.horizontal, 4)
    }

    private func ruleCard(_ rule: AutomationRule) -> some View {
        let isEditingSelected = !editorIsNew && editId == rule.id && isWideLayout
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: triggerSymbol(rule.trigger.kind))
                    .font(.system(size: 15))
                    .foregroundStyle(rule.enabled ? palette.teal : palette.inkMuted)
                    .frame(width: 34, height: 34)
                    .background(Circle().fill(rule.enabled ? palette.tealDim : palette.glassInnerPillBg))

                VStack(alignment: .leading, spacing: 2) {
                    Text(rule.name)
                        .font(.system(size: 14.5, weight: .bold))
                        .foregroundStyle(palette.inkPrimary)
                        .lineLimit(1)
                    Text(rule.description.isEmpty ? "\(triggerText(rule.trigger)) → \(actionsSummary(rule.actions))" : rule.description)
                        .font(.system(size: 11.5))
                        .foregroundStyle(palette.inkSecondary)
                        .lineLimit(2)
                }
                Spacer()

                Toggle("", isOn: Binding(
                    get: { rule.enabled },
                    set: { next in Task { await store.toggleAutomationRule(ruleId: rule.id, enabled: next) } }
                ))
                .labelsHidden()
                .tint(palette.teal)
            }

            HStack(spacing: 5) {
                Text("当 \(triggerText(rule.trigger))")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(palette.accent)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(RoundedRectangle(cornerRadius: 8).fill(palette.accentDim))
                    .lineLimit(1)

                Text("→")
                    .font(.system(size: 10.5))
                    .foregroundStyle(palette.inkMuted)

                Text(actionsSummary(rule.actions))
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(palette.teal)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(RoundedRectangle(cornerRadius: 8).fill(palette.tealDim))
                    .lineLimit(1)
            }

            if !rule.conditions.isEmpty {
                Text("前置条件：\(conditionsSummary(rule.conditions))")
                    .font(.system(size: 10.5))
                    .foregroundStyle(palette.inkMuted)
            }

            HStack(spacing: 6) {
                if rule.actions.contains(where: { $0.resourceId == "vehicle.primary" }) {
                    HStack(spacing: 3) {
                        Image(systemName: "lock.shield.fill")
                            .font(.system(size: 10))
                        Text("驻车互锁")
                            .font(.system(size: 10))
                    }
                    .foregroundStyle(palette.teal)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(RoundedRectangle(cornerRadius: 7).fill(palette.tealDim))
                }

                Text(rule.lastTriggeredAt > 0 ? "上次 \(formatTs(rule.lastTriggeredAt))" : (rule.lastMessage.isEmpty ? "待命" : rule.lastMessage))
                    .font(.system(size: 10.5))
                    .foregroundStyle(palette.inkMuted)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)

                Button("演练") {
                    Task { await store.runAutomationRule(rule, dryRun: true) }
                }
                .buttonStyle(.glass)
                .controlSize(.mini)
                .disabled(store.busyAction)

                Button("执行") {
                    Task { await store.runAutomationRule(rule, dryRun: false) }
                }
                .buttonStyle(.glassProminent)
                .tint(palette.teal)
                .controlSize(.mini)
                .disabled(store.busyAction)

                Button("编辑") {
                    loadRuleIntoEditor(rule, openSheet: !isWideLayout)
                }
                .buttonStyle(.glass)
                .controlSize(.mini)
            }
        }
        .padding(15)
        .domikiaCard(palette, radius: 20, rimColor: isEditingSelected ? palette.teal : nil)
    }

    private func ruleBuilderCard(isModal: Bool) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(editorIsNew ? "新建自动化编排" : "规则编排器")
                        .font(.system(size: 15.5, weight: .bold))
                        .foregroundStyle(palette.inkPrimary)
                    Text("触发器 → 安全前置条件 → 允许动作")
                        .font(.system(size: 11))
                        .foregroundStyle(palette.inkMuted)
                }
                Spacer()
                if !isModal {
                    Button("+ 新规则") { startNewRule() }
                        .buttonStyle(.glassProminent)
                        .tint(palette.accent)
                        .controlSize(.mini)
                }
            }

            TextField("输入规则名称（如：下班前自动预热）", text: $editName)
                .textFieldStyle(.plain)
                .padding(.horizontal, 12)
                .frame(height: 38)
                .font(.system(size: 13))
                .foregroundStyle(palette.inkPrimary)
                .domikiaInnerPill(palette, radius: 12)

            VStack(alignment: .leading, spacing: 6) {
                Text("WHEN · 触发条件")
                    .font(.system(size: 11.5, weight: .bold))
                    .foregroundStyle(palette.accent)

                let trigKinds: [(String, String)] = [
                    ("schedule", "定时"), ("tou_valley", "22:00谷电"), ("geofence", "围栏位置"),
                    ("temp_below", "低温阈值"), ("temp_above", "高温阈值"), ("charger_plugged", "插枪"),
                    ("vehicle_soc_below", "低电量"), ("manual", "仅手动"),
                ]
                FlowChipWrap(spacing: 6) {
                    ForEach(trigKinds, id: \.0) { kind, label in
                        chipBtn(label, selected: editTrigKind == kind, activeColor: palette.accent) {
                            editTrigKind = kind
                        }
                    }
                }

                if editTrigKind == "schedule" {
                    HStack(spacing: 6) {
                        ForEach(["07:40", "08:00", "18:00", "22:00"], id: \.self) { tm in
                            chipBtn(tm, selected: editTrigTime == tm, activeColor: palette.teal, fillWidth: true) {
                                editTrigTime = tm
                            }
                        }
                    }
                } else if editTrigKind == "geofence" {
                    HStack(spacing: 8) {
                        chipBtn("回到家中围栏", selected: editTrigZone == "home", activeColor: palette.teal, fillWidth: true) {
                            editTrigZone = "home"
                        }
                        chipBtn("离开家庭围栏", selected: editTrigZone == "away", activeColor: palette.amber, fillWidth: true) {
                            editTrigZone = "away"
                        }
                    }
                } else if editTrigKind == "temp_below" || editTrigKind == "temp_above" {
                    let vals: [Double] = editTrigKind == "temp_below" ? [0, 5, 8, 12] : [30, 34, 36, 40]
                    HStack(spacing: 6) {
                        ForEach(vals, id: \.self) { thr in
                            chipBtn("\(Int(thr))°C", selected: editTrigTemp == thr, activeColor: palette.amber, fillWidth: true) {
                                editTrigTemp = thr
                            }
                        }
                    }
                } else if editTrigKind == "vehicle_soc_below" {
                    HStack(spacing: 6) {
                        ForEach([20.0, 30.0, 50.0, 80.0], id: \.self) { soc in
                            chipBtn("≤\(Int(soc))%", selected: editTrigSoc == soc, activeColor: palette.teal, fillWidth: true) {
                                editTrigSoc = soc
                            }
                        }
                    }
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("IF · 叠加限制条件（可多选）")
                    .font(.system(size: 11.5, weight: .bold))
                    .foregroundStyle(palette.inkSecondary)

                FlowChipWrap(spacing: 6) {
                    ForEach(conditionOptions) { opt in
                        chipBtn(opt.label, selected: editCondKinds.contains(opt.kind), activeColor: palette.accent) {
                            toggleCondKind(opt.kind)
                        }
                    }
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("THEN · 执行动作（已验证 L1/L2，自动驻车互锁）")
                    .font(.system(size: 11.5, weight: .bold))
                    .foregroundStyle(palette.teal)

                FlowChipWrap(spacing: 6) {
                    ForEach(safeActionOptions) { opt in
                        chipBtn(opt.label, selected: editActionKeys.contains(opt.key), activeColor: palette.teal) {
                            toggleActionKey(opt.key)
                        }
                    }
                    disabledChip("🔒 解锁车门/开窗 (L4 禁)")
                    disabledChip("🔒 关哨兵/冷暖箱 (待验)")
                }
            }

            if !editorIsNew && editorHasUnsupportedFields {
                Text("此规则包含当前客户端编辑器不支持的高级触发器、条件或动作，已锁定为只读以防止覆盖丢失安全条件。")
                    .font(.system(size: 11))
                    .foregroundStyle(palette.coral)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            HStack(spacing: 8) {
                if !editorIsNew && !editId.isEmpty && !editId.hasPrefix("preset_") {
                    Button("删除") {
                        let id = editId
                        Task { await store.deleteAutomationRule(ruleId: id) }
                        editorPresented = false
                    }
                    .buttonStyle(.glassProminent)
                    .tint(palette.coral)
                    .controlSize(.small)
                }

                if !editorIsNew && !editId.isEmpty {
                    Button("演练验证") {
                        let built = (!editorIsNew && editorHasUnsupportedFields) ? (originalRule ?? buildRuleFromEditor()) : buildRuleFromEditor()
                        Task { await store.runAutomationRule(built, dryRun: true) }
                    }
                    .buttonStyle(.glass)
                    .controlSize(.small)
                    .frame(maxWidth: .infinity)
                    .disabled(store.busyAction)
                }

                Button(editorIsNew ? "创建规则" : "保存规则") {
                    guard (editorIsNew || !editorHasUnsupportedFields), !editActionKeys.isEmpty else { return }
                    let built = buildRuleFromEditor()
                    let isNew = editorIsNew
                    Task { await store.saveAutomationRule(built, isCreate: isNew) }
                    if isModal { editorPresented = false }
                }
                .buttonStyle(.glassProminent)
                .tint(palette.teal)
                .controlSize(.small)
                .frame(maxWidth: .infinity)
                .disabled(store.busyAction || (!editorIsNew && editorHasUnsupportedFields) || editActionKeys.isEmpty)
            }
        }
        .padding(16)
        .domikiaCard(palette, radius: 20)
    }

    private func chipBtn(_ title: String, selected: Bool, activeColor: Color, fillWidth: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11, weight: selected ? .bold : .regular))
                .foregroundStyle(selected ? Color.white : palette.inkSecondary)
                .padding(.horizontal, fillWidth ? 4 : 10)
                .frame(maxWidth: fillWidth ? .infinity : nil)
                .frame(height: 28)
                .background(RoundedRectangle(cornerRadius: 10).fill(selected ? activeColor : palette.glassInnerPillBg))
        }
        .buttonStyle(.plain)
    }

    private func disabledChip(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 10.5))
            .foregroundStyle(palette.inkMuted)
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(RoundedRectangle(cornerRadius: 9).fill(palette.glassInnerPillBg))
            .opacity(0.55)
    }

    private var runsCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("最近执行记录")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(palette.inkPrimary)
                Spacer()
                Text("\(store.automationRuns.count) 条")
                    .font(.system(size: 11))
                    .foregroundStyle(palette.inkMuted)
            }

            if store.automationRuns.isEmpty {
                Text("暂无触发记录，可点击规则右侧「演练」安全预览条件与驻车互锁状态。")
                    .font(.system(size: 11.5))
                    .foregroundStyle(palette.inkMuted)
            } else {
                ForEach(Array(store.automationRuns.prefix(6))) { run in
                    HStack(spacing: 8) {
                        Circle()
                            .fill(run.status == "failed" ? palette.coral : (run.status == "skipped" ? palette.amber : palette.teal))
                            .frame(width: 6, height: 6)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(run.ruleName)
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(palette.inkPrimary)
                            Text(run.summary)
                                .font(.system(size: 10.5))
                                .foregroundStyle(palette.inkSecondary)
                                .lineLimit(1)
                        }
                        Spacer()
                        Text(formatTs(run.executedAt))
                            .font(.system(size: 10.5))
                            .monospacedDigit()
                            .foregroundStyle(palette.inkMuted)
                    }
                    .padding(.vertical, 5)
                    .overlay(alignment: .bottom) {
                        Rectangle().fill(palette.border).frame(height: 0.5)
                    }
                }
            }
        }
        .padding(16)
        .domikiaCard(palette, radius: 20)
    }
}

private struct FlowChipWrap: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxW = proposal.width ?? 320
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowH: CGFloat = 0
        for sub in subviews {
            let sz = sub.sizeThatFits(.unspecified)
            if x > 0 && x + sz.width > maxW {
                x = 0
                y += rowH + spacing
                rowH = 0
            }
            x += sz.width + spacing
            rowH = max(rowH, sz.height)
        }
        return CGSize(width: maxW, height: y + rowH)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var rowH: CGFloat = 0
        for sub in subviews {
            let sz = sub.sizeThatFits(.unspecified)
            if x > bounds.minX && x + sz.width > bounds.maxX {
                x = bounds.minX
                y += rowH + spacing
                rowH = 0
            }
            sub.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(sz))
            x += sz.width + spacing
            rowH = max(rowH, sz.height)
        }
    }
}

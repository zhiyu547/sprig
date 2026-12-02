// Copyright (c) 2026 zhiyu
// SPDX-License-Identifier: LicenseRef-Sprig-NC-SA-1.0

import SwiftUI
import GitCore

struct BranchPopover: View {
    @ObservedObject var store: RepositoryStore
    @State private var query = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            TextField("搜索分支和标签", text: $query).textFieldStyle(.roundedBorder)
            HStack {
                Button { store.showBranches = false; store.sheet = WorkspaceSheet(kind: .newBranch(nil)) } label: { Label("新建分支…", systemImage: "plus") }
                Spacer()
                Button { store.loadAuxiliary() } label: { Image(systemName: "arrow.clockwise") }.help("刷新分支")
            }
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    group("本地", kind: .local)
                    group("远程", kind: .remote)
                    group("标签", kind: .tag)
                }
            }
        }.padding(16).frame(width: 400, height: 440).disabled(store.busy)
    }
    private func group(_ title: String, kind: RefKind) -> some View {
        let refs = store.refs.filter { $0.kind == kind && (query.isEmpty || $0.name.localizedCaseInsensitiveContains(query)) }
        return VStack(alignment: .leading, spacing: 6) {
            Text("\(title) · \(refs.count)").font(.caption).foregroundStyle(.secondary)
            ForEach(refs) { ref in
                Button { store.switchTo(ref) } label: {
                    HStack {
                        Image(systemName: ref.current ? "checkmark.circle.fill" : kind == .tag ? "tag" : "arrow.triangle.branch").foregroundStyle(ref.current ? Color.green : Color.secondary)
                        VStack(alignment: .leading, spacing: 2) { Text(ref.name).lineLimit(1); if !ref.upstream.isEmpty { Text(ref.upstream).font(.caption2).foregroundStyle(.secondary) } }
                        Spacer()
                    }.padding(7).frame(maxWidth: .infinity, alignment: .leading).background(ref.current ? Palette.blue.opacity(0.2) : .clear).clipShape(RoundedRectangle(cornerRadius: 6))
                }.buttonStyle(.plain).disabled(ref.current)
                .contextMenu {
                    Button("检出") { store.switchTo(ref) }.disabled(ref.current)
                    Button("基于此处新建分支…") { store.showBranches = false; store.sheet = WorkspaceSheet(kind: .newBranch(ref.oid)) }
                    Button("合并到当前分支…") { store.integrate("merge", revision: ref.oid, label: "合并 \(ref.name)") }.disabled(ref.current)
                    Button("将当前分支变基到此处…") { store.integrate("rebase", revision: ref.oid, label: "变基到 \(ref.name)") }.disabled(ref.current)
                    if kind == .local && !ref.current {
                        Divider()
                        Button("删除已合并分支…") {
                            store.showBranches = false
                            store.confirm("删除 \(ref.name)？", message: "仅删除本地分支。Git 会拒绝删除尚未合并的分支。", button: "删除分支") { store.runOperation("删除分支") { try await $0.deleteBranch(ref); return "已删除 " + ref.name } }
                        }
                    }
                }
            }
            if refs.isEmpty { Text("暂无\(title)记录").font(.caption).foregroundStyle(.tertiary) }
        }
    }
}

struct WorkspaceSheetView: View {
    @ObservedObject var store: RepositoryStore
    let sheet: WorkspaceSheet
    var body: some View {
        Group {
            switch sheet.kind {
            case .settings: SettingsSheet(store: store, settings: store.settings)
            case let .commit(preparation, push): CommitSheet(store: store, preparation: preparation, push: push)
            case let .push(oid): PushSheet(store: store, oid: oid)
            case let .newBranch(start): NameSheet(store: store, start: start, tag: false)
            case let .newTag(oid): NameSheet(store: store, start: oid, tag: true)
            case .stash: StashSheet(store: store)
            case let .aiConfirm(context, compact, intent): AIConfirmSheet(store: store, settings: store.settings, context: context, compact: compact, intent: intent)
            case let .aiResult(context, result, intent): AIResultSheet(store: store, context: context, intent: intent, result: result)
            case let .report(title, body):
                SheetFrame(store: store, title: title) { ScrollView { Text(body).font(.system(size: 12, design: .monospaced)).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(8) }.frame(height: 430) } actions: { Button("关闭") { store.sheet = nil }.keyboardShortcut(.defaultAction) }
            }
        }.preferredColorScheme(.dark)
    }
}

struct SheetFrame<Content: View, Actions: View>: View {
    @ObservedObject var store: RepositoryStore
    let title: String
    @ViewBuilder let content: () -> Content
    @ViewBuilder let actions: () -> Actions
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack { Text(title).font(.title3.weight(.semibold)); Spacer(); Button { store.sheet = nil } label: { Image(systemName: "xmark") }.buttonStyle(.plain).keyboardShortcut(.cancelAction).help("关闭") }
            Divider()
            content()
            Divider()
            HStack { Spacer(); actions() }
        }.padding(24).frame(width: 620)
    }
}

struct SettingsSheet: View {
    @ObservedObject var store: RepositoryStore
    @ObservedObject var settings: AppSettings
    @State private var editingProfile: AIProfile?
    @State private var language = "中文"
    @State private var exclusions = AIConfiguration().exclusions
    @State private var whitespace = true
    @State private var todo = true
    @State private var signOff = false
    @State private var author = ""
    @State private var name = ""
    @State private var email = ""
    @State private var feedback = ""
    @State private var savingIdentity = false
    var body: some View {
        SheetFrame(store: store, title: "Sprig 设置") {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("AI 服务").font(.headline)
                    Text("支持 Chat Completions API 和本机已安装的 CLI。确认范围后才将脱敏差异交给所选服务。").font(.caption).foregroundStyle(.secondary)
                    HStack {
                        if settings.ai.profiles.isEmpty {
                            Text("尚未保存 AI 配置").foregroundStyle(.secondary)
                        } else {
                            Picker("当前 AI 配置", selection: Binding(get: { settings.ai.selectedProfile?.id }, set: { id in
                                if let id { settings.selectAIProfile(id) }
                            })) {
                                ForEach(settings.ai.profiles) { profile in Text(profile.name).tag(Optional(profile.id)) }
                            }
                        }
                        Spacer()
                        Button("新增配置…") { editingProfile = AIProfile() }
                        Button("编辑配置…") { editingProfile = settings.ai.selectedProfile }.disabled(settings.ai.selectedProfile == nil)
                    }
                    Picker("输出语言", selection: $language) { Text("中文").tag("中文"); Text("English").tag("English") }.frame(width: 240)
                    Text("AI 排除规则 · 适用于所有配置 · 每行一个文件路径片段").font(.caption)
                    TextEditor(text: $exclusions).font(.system(size: 11, design: .monospaced)).frame(height: 72).overlay(RoundedRectangle(cornerRadius: 4).stroke(.quaternary))
                    Divider()
                    Text("提交选项").font(.headline)
                    Toggle("空白检查失败时阻止提交", isOn: $whitespace)
                    Toggle("提交检查中列出新增 TODO / FIXME", isOn: $todo)
                    Toggle("添加 Signed-off-by", isOn: $signOff)
                    labeled("覆盖作者") { TextField("可选：Name <email@example.com>", text: $author) }
                    Text("Git hooks 在提交时正常执行。项目格式化、测试、依赖扫描可接入 pre-commit；Sprig 不会替项目配置执行任意命令。").font(.caption).foregroundStyle(.secondary)
                    if store.repository != nil {
                        Divider(); Text("当前仓库身份").font(.headline)
                        labeled("姓名") { TextField("Git user.name", text: $name) }
                        labeled("邮箱") { TextField("Git user.email", text: $email) }
                        Button(savingIdentity ? "保存中…" : "保存到当前仓库") {
                            guard let repo = store.repository else { return }; savingIdentity = true
                            Task { do { try await repo.saveIdentity(name: name, email: email); feedback = "已保存当前仓库身份" } catch { feedback = error.localizedDescription }; savingIdentity = false }
                        }.disabled(savingIdentity || store.busy)
                    }
                }.textFieldStyle(.roundedBorder).padding(.trailing, 8)
            }.frame(height: 460)
            if !feedback.isEmpty { Text(feedback).font(.caption).foregroundStyle(.orange).textSelection(.enabled) }
        } actions: {
            Button("取消") { store.sheet = nil }
            Button("保存设置") { save() }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction).disabled(savingIdentity)
        }.task {
            language = settings.ai.language; exclusions = settings.ai.exclusions
            whitespace = settings.checkWhitespace; todo = settings.checkTODO; signOff = settings.signOff; author = settings.authorOverride
            if let repo = store.repository, let identity = try? await repo.identity() { name = identity.0; email = identity.1 }
        }.sheet(item: $editingProfile) { profile in
            AIProfileEditor(settings: settings, profile: profile)
        }
    }
    private func labeled<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View { HStack { Text(label).frame(width: 78, alignment: .leading); content() } }
    private func save() {
        settings.ai.language = language; settings.ai.exclusions = exclusions
        settings.checkWhitespace = whitespace; settings.checkTODO = todo; settings.signOff = signOff; settings.authorOverride = author
        settings.save(); store.sheet = nil; store.notice = "设置已保存"
    }
}

struct AIProfileEditor: View {
    @ObservedObject var settings: AppSettings
    @State var profile: AIProfile
    @Environment(\.dismiss) private var dismiss
    @State private var key = ""
    @State private var clearKey = false
    @State private var saving = false
    @State private var confirmDelete = false
    @State private var feedback = ""

    var body: some View {
        let existing = settings.ai.profiles.contains { $0.id == profile.id }
        VStack(alignment: .leading, spacing: 14) {
            Text(existing ? "编辑 AI 配置" : "新增 AI 配置").font(.title3.weight(.semibold))
            Form {
                TextField("配置名称", text: $profile.name, prompt: Text("例如工作账号"))
                Picker("服务类型", selection: $profile.cliProvider) {
                    Text("API").tag(nil as AICLIProvider?)
                    ForEach(AICLIProvider.allCases) { provider in Text(provider.title).tag(Optional(provider)) }
                }.onChange(of: profile.cliProvider) { _ in
                    profile.model = ""; profile.cliPath = nil; profile.cliEffort = nil; key = ""; clearKey = false
                }
                if let cli = profile.cliConfiguration {
                    cliFields(cli)
                } else {
                    TextField("API 地址", text: $profile.baseURL, prompt: Text("https://服务地址/v1"))
                        .onChange(of: profile.baseURL) { _ in key = ""; clearKey = false }
                    TextField("模型 ID", text: $profile.model)
                    SecureField("API Key", text: $key, prompt: Text("留空保留该配置在此地址的密钥"))
                        .disabled(clearKey)
                    if existing { Toggle("清除此地址的已存 Key", isOn: $clearKey).disabled(!key.isEmpty) }
                    Toggle("使用 max_completion_tokens 参数", isOn: $profile.modernTokenLimit)
                }
            }.textFieldStyle(.roundedBorder).disabled(saving)
            Text(profile.cliProvider == nil ? "Key 保存在 macOS 钥匙串。本机免密服务可留空。默认使用 max_tokens。" : "请先在终端完成 CLI 登录。用量按 CLI 当前的账号和模型计算。")
                .font(.caption).foregroundStyle(.secondary)
            if saving { ProgressView("正在保存配置…").controlSize(.small) }
            if !feedback.isEmpty { Text(feedback).font(.caption).foregroundStyle(.orange).textSelection(.enabled) }
            HStack {
                if existing {
                    Button("删除配置…", role: .destructive) { confirmDelete = true }
                        .confirmationDialog("删除此配置及其已保存的 API Key（如有）？", isPresented: $confirmDelete) {
                            Button("删除配置", role: .destructive) { update { try await settings.deleteAIProfile(profile.id) } }
                        }
                }
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("保存配置") {
                    update { try await settings.saveAIProfile(profile, key: clearKey ? "" : (key.isEmpty ? nil : key)) }
                }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
            }.disabled(saving)
        }.padding(24).frame(width: 540).interactiveDismissDisabled(saving)
    }

    @ViewBuilder private func cliFields(_ cli: AICLIConfiguration) -> some View {
        TextField("CLI 路径", text: Binding(get: { profile.cliPath ?? "" }, set: { profile.cliPath = $0 }),
                  prompt: Text("留空自动检测，可填写绝对路径或 ~/…"))
        let path = cli.path.trimmingCharacters(in: .whitespacesAndNewlines)
        let detection = AICLIConfiguration(provider: cli.provider, path: path)
        if let executable = try? detection.executable() {
            Text(executable.path).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
        } else {
            Text(path.isEmpty ? "尚未检测到 \(cli.provider.title)" : "路径不存在或文件不可运行").font(.caption).foregroundStyle(.orange)
        }
        HStack {
            let suggestedModels = cli.provider.suggestedModels
            TextField("模型 ID", text: $profile.model, prompt: Text("留空使用默认模型"))
            if suggestedModels.isEmpty {
                Button("CLI 默认") { profile.model = "" }.disabled(profile.model.isEmpty)
            } else {
                Menu("选择模型") {
                    Button("CLI 默认") { profile.model = "" }
                    ForEach(suggestedModels, id: \.self) { model in Button(model) { profile.model = model } }
                }
            }
        }.onChange(of: profile.model) { _ in
            if let updated = profile.cliConfiguration, !updated.availableEfforts.contains(updated.effort) { profile.cliEffort = nil }
        }
        Picker("思考强度", selection: Binding(get: { profile.cliEffort ?? .automatic }, set: { profile.cliEffort = $0 })) {
            ForEach(cli.availableEfforts) { effort in Text(effort.title).tag(effort) }
        }
    }

    private func update(_ action: @escaping @MainActor () async throws -> Void) {
        saving = true; feedback = ""
        Task {
            defer { saving = false }
            do { try await action(); dismiss() }
            catch { feedback = error.localizedDescription }
        }
    }
}

struct CommitSheet: View {
    @ObservedObject var store: RepositoryStore
    let preparation: CommitPreparation
    let push: CommitPush?
    private var actionTitle: String {
        if case .tracked? = push { return store.amend ? "修正并推送" : "提交并推送" }
        return store.amend ? "确认修正" : "确认提交"
    }
    var body: some View {
        SheetFrame(store: store, title: store.amend ? "确认修正上次提交" : "确认提交范围") {
            Text("\(store.branchTitle) · \(preparation.files.count) 个暂存文件").font(.headline)
            if store.amend { Text("将替换提交 \(preparation.stamp.head.prefix(8))。若此前已推送，普通推送可能被拒绝。").font(.caption).foregroundStyle(.orange) }
            ScrollView { VStack(alignment: .leading, spacing: 6) { ForEach(preparation.files) { file in HStack { Text(file.path); Spacer(); if file.hasWorking { Text("仅已暂存部分").foregroundStyle(.orange) } } } }.font(.system(size: 12, design: .monospaced)).frame(maxWidth: .infinity, alignment: .leading) }.frame(maxHeight: 130)
            if let source = store.aiSource, source != preparation.stamp { Text("AI 草稿生成后暂存范围已变化，请核对说明是否仍准确。必要时返回重新生成。").font(.caption).foregroundStyle(.orange) }
            Text("提交说明").font(.caption).foregroundStyle(.secondary)
            ScrollView { Text(store.commitMessage).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }.frame(height: 170)
            if !preparation.checkOutput.isEmpty { Text(store.settings.checkWhitespace ? "空白检查发现问题：请返回修复，或在设置中关闭阻止提交。" : "空白检查发现问题，将按设置继续提交。").font(.caption).foregroundStyle(.orange) }
            Text("工作区未暂存的修改会保留。Git hooks 将照常运行。").font(.caption).foregroundStyle(.secondary)
            if case let .tracked(target, strategy)? = push {
                Text("提交后将以 \(strategy.title) 同步并推送到 \(target.destination.remote)/\(target.destination.branch)。")
                    .font(.caption).foregroundStyle(.secondary)
            } else if case .chooseTarget? = push {
                Text("提交后请选择远端与目标分支。").font(.caption).foregroundStyle(.secondary)
            }
        } actions: {
            Button("返回编辑") { store.sheet = nil }
            Button(actionTitle) { store.performCommit(preparation, push: push) }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction).disabled(store.busy || (store.settings.checkWhitespace && !preparation.checkOutput.isEmpty))
        }
    }
}

struct PushSheet: View {
    @ObservedObject var store: RepositoryStore
    let oid: String
    @State private var remotes: [String] = []
    @State private var remote = ""
    @State private var branch = ""
    @State private var feedback = ""
    @State private var loading = true
    @State private var autoSync = true
    @State private var strategy: PushStrategy = .merge
    var body: some View {
        SheetFrame(store: store, title: "确认推送") {
            Text("提交 \(oid.prefix(10)) → 远程分支").font(.headline).textSelection(.enabled)
            Picker("远程仓库", selection: $remote) { ForEach(remotes, id: \.self) { Text($0).tag($0) } }
            TextField("目标分支，例如 main", text: $branch).textFieldStyle(.roundedBorder)
            Toggle("推送前自动同步远端更新", isOn: $autoSync)
            if autoSync {
                Picker("同步方式", selection: $strategy) { ForEach(PushStrategy.allCases, id: \.self) { Text($0.title).tag($0) } }.pickerStyle(.segmented)
                Text(strategy == .merge ? "保留本地提交，分叉时生成合并提交；仅落后时直接快进。" : "将本地未推送的提交重放到远端最新提交之后，提交 ID 会改变。").font(.caption).foregroundStyle(.secondary)
                Text("未提交修改会自动储藏并恢复；冲突时暂停处理。此仓库会记住你的选择。").font(.caption).foregroundStyle(.secondary)
            } else { Text("执行普通推送。远端有更新时停止并提示，不会强制覆盖。").font(.caption).foregroundStyle(.secondary) }
            if loading { ProgressView().controlSize(.small) }
            if !feedback.isEmpty { Text(feedback).foregroundStyle(.orange).font(.caption) }
        } actions: {
            Button("稍后推送") { store.sheet = nil }
            Button(autoSync ? "同步并推送" : "推送") { store.performPush(oid: oid, destination: PushDestination(remote: remote, branch: branch), autoSync: autoSync, strategy: strategy) }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction).disabled(loading || remote.isEmpty || branch.isEmpty || store.busy)
        }.task {
            guard let repo = store.repository else { loading = false; return }
            autoSync = store.autoSyncPreference; strategy = store.pushStrategyPreference
            do { remotes = try await repo.remotes(); let suggestion = try await repo.pushSuggestion(); remote = suggestion.remote; branch = suggestion.branch == "(detached)" ? "" : suggestion.branch; if remotes.isEmpty { feedback = "当前仓库没有远端。请先通过 Git 配置 remote，再重新打开推送。" } }
            catch { feedback = error.localizedDescription }; loading = false
        }
    }
}

struct NameSheet: View {
    @ObservedObject var store: RepositoryStore
    let start: String?
    let tag: Bool
    @State private var name = ""
    var body: some View {
        SheetFrame(store: store, title: tag ? "新建标签" : "新建并切换分支") {
            TextField(tag ? "标签名称" : "分支名称", text: $name).textFieldStyle(.roundedBorder)
            Text("起点：" + (start.map { String($0.prefix(10)) } ?? store.branchTitle)).font(.caption).foregroundStyle(.secondary)
        } actions: {
            Button("取消") { store.sheet = nil }
            Button("创建") {
                store.sheet = nil
                if tag, let start { store.runOperation("新建标签") { try await $0.createTag(name, revision: start); return "已创建标签 " + name } }
                else { store.runOperation("新建分支") { try await $0.createBranch(name, start: start); return "已创建并切换到 " + name } }
            }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction).disabled(name.isEmpty || store.busy)
        }
    }
}
struct StashSheet: View {
    @ObservedObject var store: RepositoryStore
    @State private var message = ""
    @State private var untracked = false
    var body: some View {
        SheetFrame(store: store, title: "储藏当前修改") {
            TextField("储藏说明（可选）", text: $message).textFieldStyle(.roundedBorder)
            Toggle("包含未进行版本管理的文件", isOn: $untracked)
            Text("使用 Git Stash 保存修改并清理工作区。恢复时保留原有暂存状态；储藏记录仍会保留。").font(.caption).foregroundStyle(.secondary)
        } actions: {
            Button("取消") { store.sheet = nil }
            Button("储藏") { store.sheet = nil; store.runOperation("储藏修改") { try await $0.stashSave(message, includeUntracked: untracked) } }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction).disabled(store.busy)
        }
    }
}
struct AIConfirmSheet: View {
    @ObservedObject var store: RepositoryStore
    @ObservedObject var settings: AppSettings
    let context: AIContext
    let compact: AIContext?
    let intent: AIIntent
    @State private var previewIndex = 0
    @State private var sendFullDiff = false

    var body: some View {
        let payload = intent == .review || sendFullDiff ? context : compact
        let batches = payload?.batches ?? []
        let profiles = settings.ai.configuredProfiles
        let profile = profiles.first { $0.id == settings.ai.selectedID } ?? profiles.first
        let cli = profile?.cliConfiguration
        let cliResolution = cli.map { configuration in Result { try configuration.executable() } }
        let cliExecutable = cliResolution.flatMap { try? $0.get() }
        SheetFrame(store: store, title: !context.canGenerate ? "暂无可发送的暂存内容" : intent == .commit ? "生成提交说明" : "AI 检查暂存代码") {
            Text(context.coverage).font(.headline)
            if let profile {
                Picker("AI 配置", selection: Binding(get: { Optional(profile.id) }, set: { id in
                    if let id { settings.selectAIProfile(id) }
                })) {
                    ForEach(profiles) { item in Text(item.name).tag(Optional(item.id)) }
                }
                if let cli, let cliResolution {
                    HStack {
                        Text("\(cli.provider.title) · 模型 \(cli.model.isEmpty ? "CLI 默认" : cli.model) · 思考强度 \(cli.effort.title)")
                            .font(.caption).foregroundStyle(.secondary)
                        if cli.provider == .codex && !cli.model.isEmpty {
                            Button("设为 CLI 默认") { settings.useDefaultCodexModel(profile.id) }
                                .controlSize(.small)
                        }
                    }
                    switch cliResolution {
                    case .success(let executable):
                        Text(executable.path).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                    case .failure(let error):
                        Text(error.localizedDescription).font(.caption).foregroundStyle(.orange)
                    }
                } else {
                    Text("\((try? profile.configuration.endpoint().absoluteString) ?? profile.baseURL)\n模型 \(profile.model)")
                        .font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                }
            }
            if intent == .commit, context.canGenerate {
                Picker("发送范围", selection: $sendFullDiff) {
                    Text("省 Token").tag(false)
                    Text("完整差异").tag(true)
                }.pickerStyle(.segmented).onChange(of: sendFullDiff) { _ in previewIndex = 0 }
            }
            if let payload, payload.canGenerate {
                let unit = cli == nil ? "请求" : " CLI 调用"
                let calls = batches.count == 1 ? "1 次\(unit)" : (intent == .commit ? "至少 \(batches.count + 1) 次\(unit)（含汇总）" : "\(batches.count) 次\(unit)")
                Text("差异约 \((payload.patch.utf8.count + 999) / 1000) KB · " + calls)
                    .font(.subheadline.weight(.medium)).foregroundStyle(Palette.mint)
                if let omitted = payload.omittedChangedLines {
                    Text(omitted == 0 ? "保留增删行，省略未改上下文。" : "保留各文件的改动统计并选取片段，省略 \(omitted) 行增删内容。请核对生成的说明。")
                        .font(.caption).foregroundStyle(.secondary)
                }
            } else if context.canGenerate {
                Text("文件摘要超出 \(AIContext.compactCommitBytes / 1000) KB。请缩小暂存范围，或切换到完整差异查看用量。")
                    .font(.caption).foregroundStyle(.orange)
            }
            if batches.count > 1 {
                Text("会多次调用当前 AI 服务，耗时与用量随改动增加；可随时取消，整次最多等待 10 分钟。")
                    .font(.caption).foregroundStyle(.secondary)
                HStack {
                    Text("差异预览 · 第 \(previewIndex + 1) / \(batches.count) 段").font(.caption)
                    Spacer()
                    Button("上一段") { previewIndex -= 1 }.disabled(previewIndex == 0)
                    Button("下一段") { previewIndex += 1 }.disabled(previewIndex + 1 >= batches.count)
                }
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if !context.included.isEmpty { Text("发送文件").font(.caption.bold()); Text(context.included.joined(separator: "\n")).font(.caption) }
                    if !context.redacted.isEmpty { Text("已在本机脱敏\n" + context.redacted.joined(separator: "\n")).font(.caption).foregroundStyle(Palette.mint) }
                    if !context.excluded.isEmpty { Text("已排除\n" + context.excluded.joined(separator: "\n")).font(.caption).foregroundStyle(.orange) }
                    Divider()
                    if batches.indices.contains(previewIndex) {
                        let batch = batches[previewIndex]
                        if !batch.continuation.isEmpty { Text(batch.continuation).font(.caption).foregroundStyle(.secondary) }
                        Text(batch.patch).font(.system(size: 11, design: .monospaced)).textSelection(.enabled)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.frame(height: 300)
            Text(context.canGenerate ? "发送当前预览的差异和覆盖统计。分段汇总还会发送分析结果，排除清单仅在本机展示。" : "所选文件均已排除，尚未调用 AI。请根据上方原因调整排除规则或选择其他暂存文件。").font(.caption).foregroundStyle(.secondary)
        } actions: {
            Button("返回") { store.sheet = nil }
            if !context.excluded.isEmpty || (cli != nil && cliExecutable == nil) { Button("AI 设置…") { store.sheet = WorkspaceSheet(kind: .settings) } }
            Button("确认并" + (intent == .commit ? "生成" : "检查")) {
                if let payload, let profile { store.generateAI(payload, intent: intent, profile: profile, cliExecutable: cliExecutable) }
            }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                .disabled(payload?.canGenerate != true || profile == nil || (cli != nil && cliExecutable == nil))
        }
    }
}
struct AIResultSheet: View {
    @ObservedObject var store: RepositoryStore
    let context: AIContext
    let intent: AIIntent
    let result: AIResult
    @State private var text: String
    @State private var showUsage = false

    init(store: RepositoryStore, context: AIContext, intent: AIIntent, result: AIResult) {
        self.store = store; self.context = context; self.intent = intent; self.result = result
        _text = State(initialValue: result.text)
    }

    var body: some View {
        SheetFrame(store: store, title: intent == .commit ? "检查 AI 生成的提交说明" : "AI 检查结果") {
            Text(context.coverage).font(.caption).foregroundStyle(.secondary)
            HStack {
                Text("Token 用量 · " + usageLine(result.totalUsage))
                    .help("输入 Token 数包含缓存命中的部分。")
                if result.requests.count > 1 {
                    Spacer()
                    Button("逐次用量（\(result.requests.count)）") { showUsage.toggle() }
                        .controlSize(.small)
                        .popover(isPresented: $showUsage) {
                            ScrollView {
                                VStack(alignment: .leading, spacing: 8) {
                                    ForEach(result.requests.indices, id: \.self) { index in
                                        Text("第 \(index + 1) 次 · " + usageLine(result.requests[index]))
                                    }
                                }.padding(12).frame(maxWidth: .infinity, alignment: .leading)
                            }.frame(width: 400, height: min(216, CGFloat(result.requests.count) * 26 + 24))
                        }
                }
            }.font(.caption).foregroundStyle(.secondary)
            if let omitted = context.omittedChangedLines, omitted > 0 {
                Text("此说明基于精简片段，省略了 \(omitted) 行增删内容。请核对关键改动。").font(.caption).foregroundStyle(.orange)
            }
            if context.batches.count > 1 { Text(intent == .commit ? "已分 \(context.batches.count) 段分析并汇总，请核对是否遗漏关键改动。" : "已分 \(context.batches.count) 段审查，跨段关联可能未发现。").font(.caption).foregroundStyle(.secondary) }
            if !context.redacted.isEmpty { Text("已基于脱敏后的差异生成，未分析敏感值本身。").font(.caption).foregroundStyle(Palette.mint) }
            if !context.excluded.isEmpty { Text("不包含：" + context.excluded.joined(separator: "、")).font(.caption).foregroundStyle(.orange).lineLimit(3) }
            TextEditor(text: $text).font(.system(size: 13, design: .monospaced)).frame(height: 370).overlay(RoundedRectangle(cornerRadius: 6).stroke(.quaternary))
            Text("请核对事实与覆盖范围。AI 输出不代表已执行编译或测试。").font(.caption).foregroundStyle(.secondary)
        } actions: {
            Button("复制") { copyText(text) }
            Button("关闭") { store.sheet = nil }
            if intent == .commit { Button("使用此说明") { store.useAIDraft(text, context: context) }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction).disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) }
        }
    }

    private func usageLine(_ usage: AIUsage) -> String {
        "输入 \(usage.inputTokens?.formatted() ?? "未知") · 缓存命中 \(usage.cachedTokens?.formatted() ?? "未知") · 输出 \(usage.outputTokens?.formatted() ?? "未知")"
    }
}

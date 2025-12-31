import AppKit
import SwiftData
import SwiftUI

struct ContentView: View {
    @Environment(\.modelContext) private var modelContext

    @AppStorage("purelearn.cleanMode") private var cleanModeEnabled: Bool = true

    // 中文说明：显式指定根类型，避免编译器在某些工具链下推断失败。
    @Query(sort: [SortDescriptor<LearningItem>(\.createdAt, order: .reverse)])
    private var allItems: [LearningItem]

    @Query(sort: [SortDescriptor<LearningFolder>(\.createdAt, order: .reverse)])
    private var allFolders: [LearningFolder]

    @State private var selectedItem: LearningItem?

    @State private var selectedItemIds: Set<UUID> = []
    @State private var isSelectMode: Bool = false

    @State private var showAddSheet: Bool = false
    @State private var showEditTitleSheet: Bool = false

    // 中文说明：用于“添加后检测是否为合集/多P”。
    @State private var pendingCollectionCheckItemID: UUID?
    @State private var pendingCollectionPrompt: PendingCollectionPrompt?
    @State private var showCollectionPrompt: Bool = false

    @State private var isImporting: Bool = false
    @State private var importDone: Int = 0
    @State private var importTotal: Int = 0

    @AppStorage("purelearn.didClearCollections.20251230")
    private var didClearCollectionsOnce: Bool = false

    @StateObject private var webBridge = WebViewBridge()

    @State private var showCleanFailureAlert: Bool = false
    @State private var cleanFailureMessage: String = ""

    // 中文说明：显式 init 用来避免编译器生成的 memberwise init 干扰 App 入口调用。
    init() {}

    var body: some View {
        NavigationSplitView {
            sidebar
        } detail: {
            detail
        }
        .onAppear {
            webBridge.onMessage = handleWebMessage(_:)  // 关键：把网页事件统一从这里入库
        }
        .task {
            await clearCollectionsIfNeededOnce()
        }
        .onChange(of: webBridge.cleanApplyFailure) { _, failure in
            guard let failure, !failure.isEmpty else { return }
            // 自动降级：避免“净化打不开导致一直遮罩/白屏”的体验。
            cleanFailureMessage = failure
            showCleanFailureAlert = true
            cleanModeEnabled = false
        }
        .onChange(of: selectedItem?.id) { _, newValue in
            // 需求：默认点开项目时就是纯净模式
            if newValue != nil {
                cleanModeEnabled = true
            }
        }
        .sheet(isPresented: $showAddSheet) {
            AddLinkSheet { item in
                selectedItem = item
                pendingCollectionCheckItemID = item.id
            }
        }
        .sheet(isPresented: $showEditTitleSheet) {
            if let item = selectedItem {
                EditTitleSheet(item: item)
            }
        }
        .toolbar {
            ToolbarItemGroup {
                Button {
                    showAddSheet = true
                } label: {
                    Label("添加", systemImage: "plus")
                }

                Toggle(isOn: $cleanModeEnabled) {
                    Text("净化模式")
                }
            }
        }
        .confirmationDialog(
            "检测到合集",
            isPresented: $showCollectionPrompt,
            presenting: pendingCollectionPrompt
        ) { prompt in
            Button("添加合集") {
                Task { @MainActor in
                    await importCollection(prompt)
                }
            }
            Button("仅添加当前视频") {
                pendingCollectionCheckItemID = nil
                pendingCollectionPrompt = nil
            }
            Button("取消", role: .cancel) {
                pendingCollectionCheckItemID = nil
                pendingCollectionPrompt = nil
            }
        } message: { prompt in
            Text(prompt.message)
        }
        .alert("已自动切回原始页面", isPresented: $showCleanFailureAlert) {
            Button("知道了") {}
        } message: {
            Text(cleanFailureMessage)
        }
    }

    private var sidebar: some View {
        List {
            // 选择模式控制栏
            HStack(spacing: 12) {
                Button(action: toggleSelectMode) {
                    Label(
                        isSelectMode ? "取消" : "编辑", systemImage: isSelectMode ? "xmark" : "ellipsis"
                    )
                }

                if isSelectMode {
                    Button(action: selectAll) {
                        Label("全选", systemImage: "checkmark.circle")
                    }

                    Button(action: deleteSelected) {
                        Label("删除", systemImage: "trash")
                    }
                    .disabled(selectedItemIds.isEmpty)

                    Spacer()
                }
            }
            .font(.caption)
            .padding(.vertical, 8)

            ForEach(allFolders) { folder in
                DisclosureGroup(folder.name) {
                    ForEach(items(in: folder)) { item in
                        itemRow(item)
                    }
                }
                .contextMenu {
                    Button("删除文件夹（含全部条目）") {
                        delete(folder)
                    }
                }
            }

            if !ungroupedItems.isEmpty {
                Section("未分组") {
                    ForEach(ungroupedItems) { item in
                        itemRow(item)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func itemRow(_ item: LearningItem) -> some View {
        HStack {
            if isSelectMode {
                Image(
                    systemName: selectedItemIds.contains(item.id)
                        ? "checkmark.circle.fill" : "circle"
                )
                .foregroundColor(selectedItemIds.contains(item.id) ? .blue : .gray)
                .onTapGesture {
                    toggleItemSelection(item.id)
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                Text(item.displayTitle)
                    .lineLimit(1)
                    .foregroundStyle(item.isCompleted ? .secondary : .primary)
                Text("\(Int(item.progressPercent * 100))%")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if item.isCompleted {
                Text("已完成")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            if isSelectMode {
                toggleItemSelection(item.id)
            } else {
                // 中文说明：用 tapGesture 代替 List 行内 Button，减少"有时点不动"的问题。
                selectedItem = item
            }
        }
        .listRowBackground(
            (selectedItem?.id == item.id)
                ? Color.accentColor.opacity(0.15)
                : (item.isCompleted ? Color.secondary.opacity(0.06) : Color.clear)
        )
        .contextMenu {
            Button("修改标题") {
                selectedItem = item
                showEditTitleSheet = true
            }
            Button("删除") {
                delete(item)
            }
        }
    }

    private var detail: some View {
        ZStack {
            if let url = selectedURL {
                PlayerWebView(url: url, cleanModeEnabled: cleanModeEnabled, bridge: webBridge)
            } else {
                ContentUnavailableView("请选择一个学习条目", systemImage: "play.rectangle")
            }

            // 中文说明：加载遮罩，避免纯净样式注入前页面闪一下。
            if selectedURL != nil
                && (webBridge.isLoading || (cleanModeEnabled && !webBridge.isCleanApplied))
            {
                VStack(spacing: 12) {
                    ProgressView()
                    Text("正在加载…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(.background)
            }
        }
    }

    private var selectedURL: URL? {
        guard let selectedItem else { return nil }
        return URL(string: selectedItem.url)
    }
    private var displayItems: [LearningItem] {
        // 最小排序：未完成优先，其次最近观看，其次创建时间
        allItems.sorted { a, b in
            if a.isCompleted != b.isCompleted { return a.isCompleted == false }
            let at = a.lastWatchedAt ?? a.createdAt
            let bt = b.lastWatchedAt ?? b.createdAt
            return at > bt
        }
    }

    private func items(in folder: LearningFolder) -> [LearningItem] {
        allItems
            .filter { $0.folder?.id == folder.id }
            .sorted { a, b in
                let ai = a.sortIndex ?? Int.max
                let bi = b.sortIndex ?? Int.max
                if ai != bi { return ai < bi }
                return a.createdAt < b.createdAt
            }
    }

    private var ungroupedItems: [LearningItem] {
        displayItems.filter { $0.folder == nil }
    }

    private func toggleSelectMode() {
        isSelectMode.toggle()
        if !isSelectMode {
            selectedItemIds.removeAll()
        }
    }

    private func toggleItemSelection(_ itemID: UUID) {
        if selectedItemIds.contains(itemID) {
            selectedItemIds.remove(itemID)
        } else {
            selectedItemIds.insert(itemID)
        }
    }

    private func selectAll() {
        selectedItemIds = Set(allItems.map { $0.id })
    }

    private func deleteSelected() {
        let itemsToDelete = allItems.filter { selectedItemIds.contains($0.id) }
        for item in itemsToDelete {
            modelContext.delete(item)
        }
        do {
            try modelContext.save()
            Log.data.info("deleted \(itemsToDelete.count) items")
        } catch {
            Log.data.error("bulk delete save failed: \(String(describing: error))")
        }
        selectedItemIds.removeAll()
        if selectedItem != nil && itemsToDelete.contains(where: { $0.id == selectedItem?.id }) {
            selectedItem = nil
        }
    }

    private func delete(_ item: LearningItem) {
        modelContext.delete(item)
        do {
            try modelContext.save()
        } catch {
            Log.data.error("delete save failed: \(String(describing: error))")
        }
        if selectedItem?.id == item.id {
            selectedItem = nil
        }
    }

    private func delete(_ folder: LearningFolder) {
        // 中文说明：显式 cascade，避免模型演进时 deleteRule 产生不一致。
        let folderID = folder.id
        let itemsToDelete = allItems.filter { $0.folder?.id == folderID }
        for item in itemsToDelete {
            modelContext.delete(item)
        }
        modelContext.delete(folder)

        do {
            try modelContext.save()
        } catch {
            Log.data.error("folder delete save failed: \(String(describing: error))")
        }

        if selectedItem?.folder?.id == folderID {
            selectedItem = nil
        }
    }

    private func handleWebMessage(_ message: [String: Any]) {
        guard let type = message["type"] as? String else { return }
        let payload = message["payload"] as? [String: Any] ?? [:]

        switch type {
        case "installed":
            Log.web.debug("script installed")

        case "ua":
            if let ua = payload["ua"] as? String {
                Log.web.info("userAgent: \(ua, privacy: .public)")
            }

        case "ready":
            Log.web.debug("player ready: \(String(describing: payload))")
            // 如果已记录进度，尝试自动跳转
            if let item = selectedItem, item.lastPositionSeconds > 1 {
                webBridge.seek(to: item.lastPositionSeconds)
            }

            // 尝试获取一次 metadata：用于标题更新，以及“添加后检测是否为合集/多P”。
            if selectedItem != nil {
                webBridge.requestPages()
            }

        case "progress":
            guard let item = selectedItem else { return }

            // 关键修复：验证 progress 消息的 bvid 是否匹配当前选中的视频
            // 这样可以防止切换视频时，旧视频的进度被错误地保存到新视频上
            let bvid = (payload["bvid"] as? String) ?? ""
            guard !bvid.isEmpty && bvid == item.bvid else {
                Log.data.debug(
                    "progress ignored: bvid mismatch (got \(bvid, privacy: .public), expected \(item.bvid, privacy: .public))"
                )
                return
            }

            let current = (payload["currentTime"] as? Double) ?? 0
            let duration = (payload["duration"] as? Double) ?? 0
            let ended = (payload["ended"] as? Bool) ?? false

            // 关键逻辑：90% 判定完成
            let percent = (duration > 0) ? (current / duration) : 0
            let completed = ended || percent >= 0.9

            // 只在“有意义变化”时写库，避免频繁写入导致代码噪音和性能问题
            let shouldPersist = abs(item.lastPositionSeconds - current) >= 3 || ended
            guard shouldPersist else { return }

            item.lastPositionSeconds = current
            item.durationSeconds = duration
            item.isCompleted = completed
            item.lastWatchedAt = Date()

            do {
                try modelContext.save()
                Log.data.debug(
                    "progress saved: \(item.bvid, privacy: .public) p\(item.page) \(Int(percent * 100))%"
                )
            } catch {
                Log.data.error("progress save failed: \(String(describing: error))")
            }

        case "pages":
            updateSelectedItemTitle(payload)
            detectCollectionIfNeeded(payload)

        case "error":
            Log.web.error("js error: \(String(describing: payload), privacy: .public)")

        default:
            break
        }
    }

    private func updateSelectedItemTitle(_ payload: [String: Any]) {
        guard let item = selectedItem else { return }
        guard let bvid = payload["bvid"] as? String, !bvid.isEmpty, bvid == item.bvid else {
            return
        }

        let baseTitle = ((payload["title"] as? String) ?? "").trimmingCharacters(
            in: .whitespacesAndNewlines)
        let pages = (payload["pages"] as? [[String: Any]]) ?? []
        guard let p = pages.first(where: { (($0["page"] as? Int) ?? 0) == item.page }) else {
            return
        }
        let part = ((p["part"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)

        // 规则：标题名称 + P名
        let safeBase = baseTitle.isEmpty ? item.bvid : baseTitle
        let newTitle: String
        if part.isEmpty {
            newTitle = "\(safeBase) · P\(item.page)"
        } else {
            newTitle = "\(safeBase) · \(part)"
        }

        // 如果用户手动改过标题，就不自动覆盖。
        // 这里用一个最简单的策略：只有在 title 为空或等于默认回退格式时才覆盖。
        if item.title.isEmpty || item.title == "\(item.bvid) · P\(item.page)" {
            item.title = newTitle
            do {
                try modelContext.save()
                Log.data.debug("auto title updated: \(item.bvid, privacy: .public) p\(item.page)")
            } catch {
                Log.data.error("auto title save failed: \(String(describing: error))")
            }
        }
    }

    private func detectCollectionIfNeeded(_ payload: [String: Any]) {
        guard let item = selectedItem else { return }
        guard let pendingID = pendingCollectionCheckItemID, pendingID == item.id else { return }

        // 已经在文件夹里，就不再提示。
        if item.folder != nil {
            pendingCollectionCheckItemID = nil
            return
        }

        let bvid = (payload["bvid"] as? String) ?? ""
        guard !bvid.isEmpty, bvid == item.bvid else { return }

        let title = ((payload["title"] as? String) ?? "").trimmingCharacters(
            in: .whitespacesAndNewlines)
        let seasonTitle = ((payload["seasonTitle"] as? String) ?? "").trimmingCharacters(
            in: .whitespacesAndNewlines)
        let episodesRaw = (payload["episodes"] as? [[String: Any]]) ?? []
        let pagesRaw = (payload["pages"] as? [[String: Any]]) ?? []

        if !episodesRaw.isEmpty {
            let episodes: [EpisodeMeta] = episodesRaw.compactMap { raw in
                let ebvid = (raw["bvid"] as? String) ?? ""
                let etitle = ((raw["title"] as? String) ?? "").trimmingCharacters(
                    in: .whitespacesAndNewlines)
                guard !ebvid.isEmpty else { return nil }
                return EpisodeMeta(bvid: ebvid, title: etitle)
            }
            if !episodes.isEmpty {
                pendingCollectionPrompt = .season(
                    baseTitle: (seasonTitle.isEmpty ? title : seasonTitle),
                    episodes: episodes
                )
                showCollectionPrompt = true
                return
            }
        }

        if pagesRaw.count > 1 {
            let pages: [PageMeta] = pagesRaw.compactMap { raw in
                let page = (raw["page"] as? Int) ?? 0
                let part = ((raw["part"] as? String) ?? "").trimmingCharacters(
                    in: .whitespacesAndNewlines)
                guard page > 0 else { return nil }
                return PageMeta(page: page, part: part)
            }
            if pages.count > 1 {
                pendingCollectionPrompt = .pages(
                    bvid: bvid,
                    baseTitle: title,
                    pages: pages
                )
                showCollectionPrompt = true
                return
            }
        }

        // 不是合集/多P：清理 pending。
        pendingCollectionCheckItemID = nil
        pendingCollectionPrompt = nil
    }

    @MainActor
    private func importCollection(_ prompt: PendingCollectionPrompt) async {
        guard let item = selectedItem else {
            pendingCollectionCheckItemID = nil
            pendingCollectionPrompt = nil
            return
        }

        isImporting = true
        importDone = 0
        importTotal = prompt.totalCount

        let folder = createFolderIfNeeded(baseName: prompt.folderNameFallback)

        switch prompt {
        case .season(_, let episodes):
            await importSeasonEpisodesIntoFolder(folder, episodes: episodes)

        case .pages(let bvid, let baseTitle, let pages):
            await importPagesIntoFolder(folder, bvid: bvid, baseTitle: baseTitle, pages: pages)
        }

        // 确保当前选中条目也在文件夹里（如果是重复条目，会在 upsert 时处理）。
        if item.folder == nil {
            item.folder = folder
            item.sortIndex = max(1, item.page)
            do { try modelContext.save() } catch {
                Log.data.error("folder attach save failed: \(String(describing: error))")
            }
        }

        isImporting = false
        pendingCollectionCheckItemID = nil
        pendingCollectionPrompt = nil
    }

    @MainActor
    private func createFolderIfNeeded(baseName: String) -> LearningFolder {
        let existingNames = Set(allFolders.map { $0.name })
        var name = baseName.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty { name = "新合集" }

        if !existingNames.contains(name) {
            let folder = LearningFolder(name: name)
            modelContext.insert(folder)
            do { try modelContext.save() } catch {
                Log.data.error("folder create save failed: \(String(describing: error))")
            }
            return folder
        }

        // 重名就加序号
        var i = 2
        while existingNames.contains("\(name) (\(i))") {
            i += 1
        }
        let folder = LearningFolder(name: "\(name) (\(i))")
        modelContext.insert(folder)
        do { try modelContext.save() } catch {
            Log.data.error("folder create save failed: \(String(describing: error))")
        }
        return folder
    }

    @MainActor
    private func upsertItem(
        bvid: String,
        page: Int,
        url: URL,
        title: String,
        folder: LearningFolder,
        sortIndex: Int
    ) {
        let fetch = FetchDescriptor<LearningItem>(
            predicate: #Predicate {
                $0.bvid == bvid && $0.page == page
            })
        if let existing = try? modelContext.fetch(fetch).first {
            existing.folder = folder
            existing.sortIndex = sortIndex
            if existing.title.isEmpty || existing.title == "\(existing.bvid) · P\(existing.page)" {
                existing.title = title
            }
            return
        }

        let item = LearningItem(
            bvid: bvid,
            page: page,
            url: url.absoluteString,
            title: title
        )
        item.folder = folder
        item.sortIndex = sortIndex
        modelContext.insert(item)
    }

    @MainActor
    private func importSeasonEpisodesIntoFolder(_ folder: LearningFolder, episodes: [EpisodeMeta])
        async
    {
        importTotal = episodes.count
        importDone = 0

        for (index, ep) in episodes.enumerated() {
            var components = URLComponents()
            components.scheme = "https"
            components.host = "www.bilibili.com"
            components.path = "/video/\(ep.bvid)/"
            components.queryItems = [URLQueryItem(name: "p", value: "1")]
            guard let url = components.url else { continue }

            let display = ep.title.isEmpty ? ep.bvid : ep.title
            upsertItem(
                bvid: ep.bvid,
                page: 1,
                url: url,
                title: display,
                folder: folder,
                sortIndex: index + 1
            )

            do { try modelContext.save() } catch {
                Log.data.error("import save failed: \(String(describing: error))")
            }

            importDone = index + 1
            if index % 2 == 0 { await Task.yield() }
        }
    }

    @MainActor
    private func importPagesIntoFolder(
        _ folder: LearningFolder,
        bvid: String,
        baseTitle: String,
        pages: [PageMeta]
    ) async {
        let safeBase = baseTitle.isEmpty ? bvid : baseTitle
        let ordered = pages.sorted { $0.page < $1.page }

        importTotal = ordered.count
        importDone = 0

        for (index, p) in ordered.enumerated() {
            var components = URLComponents()
            components.scheme = "https"
            components.host = "www.bilibili.com"
            components.path = "/video/\(bvid)/"
            components.queryItems = [URLQueryItem(name: "p", value: String(p.page))]
            guard let url = components.url else { continue }

            let display = p.part.isEmpty ? "\(safeBase) · P\(p.page)" : "\(safeBase) · \(p.part)"
            upsertItem(
                bvid: bvid,
                page: p.page,
                url: url,
                title: display,
                folder: folder,
                sortIndex: index + 1
            )

            do { try modelContext.save() } catch {
                Log.data.error("import save failed: \(String(describing: error))")
            }

            importDone = index + 1
            if index % 3 == 0 { await Task.yield() }
        }
    }

    @MainActor
    private func clearCollectionsIfNeededOnce() async {
        guard !didClearCollectionsOnce else { return }

        let folderFetch = FetchDescriptor<LearningFolder>()
        let folders = (try? modelContext.fetch(folderFetch)) ?? []
        guard !folders.isEmpty else {
            didClearCollectionsOnce = true
            return
        }

        for folder in folders {
            let folderID = folder.id
            let itemsToDelete = allItems.filter { $0.folder?.id == folderID }
            for item in itemsToDelete {
                modelContext.delete(item)
            }
            modelContext.delete(folder)
        }

        do {
            try modelContext.save()
            Log.data.info("collections cleared (one-time)")
        } catch {
            Log.data.error("collections clear save failed: \(String(describing: error))")
        }

        didClearCollectionsOnce = true
    }
}

private struct EpisodeMeta: Hashable {
    let bvid: String
    let title: String
}

private struct PageMeta: Hashable {
    let page: Int
    let part: String
}

private enum PendingCollectionPrompt: Hashable {
    case season(baseTitle: String, episodes: [EpisodeMeta])
    case pages(bvid: String, baseTitle: String, pages: [PageMeta])

    var totalCount: Int {
        switch self {
        case .season(_, let episodes): return episodes.count
        case .pages(_, _, let pages): return pages.count
        }
    }

    var folderNameFallback: String {
        switch self {
        case .season(let baseTitle, _):
            return baseTitle
        case .pages(_, let baseTitle, _):
            return baseTitle
        }
    }

    var message: String {
        switch self {
        case .season(let baseTitle, let episodes):
            let name = baseTitle.isEmpty ? "合集" : baseTitle
            return "该链接是合集（\(name)），共 \(episodes.count) 条。\n是否添加整个合集？"
        case .pages(_, let baseTitle, let pages):
            let name = baseTitle.isEmpty ? "该视频" : baseTitle
            return "检测到多P（\(name)），共 \(pages.count) P。\n是否添加全部分P？"
        }
    }
}

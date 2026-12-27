import SwiftUI

struct CatalogPanel: View {
    @ObservedObject var q: Queue
    @ObservedObject var updater: CatalogUpdater
    @ObservedObject var content: ContentCatalog
    @Environment(\.dismiss) private var dismiss
    @State private var section = Section.games
    @State private var search = ""
    @State private var details = false
    @State private var rows = [ContentRow]()

    private enum Section: String, CaseIterable {
        case games = "Games", updates = "Updates", dlc = "DLC"
        func includes(_ row: ContentRow) -> Bool {
            switch self {
            case .games: return !row.isDLC
            case .updates: return row.update
            case .dlc: return row.isDLC
            }
        }
    }

    private var busy: Bool { q.busy || content.checking || updater.checking }

    private func compare() {
        rows = ContentReport(snapshot: content.snapshot, inventory: q.library, entries: q.entries,
                             catalog: updater.catalog).rows
    }

    private func check(manual: Bool) async {
        let inventory = await q.verify(includeEmpty: true)
        compare()
        let games = ContentReport.games(inventory, entries: q.entries)
        async let identity: Void = manual ? updater.check() : ()
        await content.refresh(games: games, force: manual, online: manual || updater.automatic)
        await identity
        compare()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Image(systemName: "books.vertical.fill")
                    .font(.system(size: 22)).foregroundStyle(.white)
                    .frame(width: 42, height: 42).background(.blue.gradient, in: RoundedRectangle(cornerRadius: 11))
                VStack(alignment: .leading, spacing: 3) {
                    Text("Content Catalog").font(.title2.bold())
                    Text(summary).font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                if busy { ProgressView().controlSize(.small) }
                Button("Sources", systemImage: "info.circle") { details.toggle() }
                    .popover(isPresented: $details) { sources }
                Button("Check Now", systemImage: "arrow.clockwise") {
                    Task { await check(manual: true) }
                }.disabled(busy)
            }
            HStack(spacing: 18) {
                Picker("Content", selection: $section) {
                    ForEach(Section.allCases, id: \.self) { tab in
                        Text("\(tab.rawValue)  \(rows.filter(tab.includes).count)").tag(tab)
                    }
                }.pickerStyle(.segmented).labelsHidden().frame(width: 355)
                Spacer()
                TextField("Search by name or title ID", text: $search)
                    .textFieldStyle(.roundedBorder).frame(width: 235)
            }
            if !q.inventoryError.isEmpty {
                Label(q.inventoryError, systemImage: "wifi.exclamationmark").foregroundStyle(.orange)
            } else if !Inventory.paired {
                Text("Pair Switch Control to compare installed versions.").foregroundStyle(.secondary)
            }
            if !content.snapshot.failures.isEmpty || content.saveFailed || updater.error != nil {
                Label("Some metadata is unavailable or cached. See Sources for details.", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
            }
            table
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Toggle("Include Nintendo eShop (US)", isOn: $content.storefront)
                        .disabled(busy)
                        .onChange(of: content.storefront) { _, enabled in
                            if enabled {
                                let games = ContentReport.games(q.library, entries: q.entries)
                                Task { await content.refresh(games: games) }
                            }
                        }
                    Text("Looks up game IDs at Nintendo for names and related DLC. Public version lists can lag.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(22).frame(width: 780, height: 545)
        .task { await check(manual: false) }
        .onChange(of: content.checking) { _, checking in if !checking { compare() } }
        .onChange(of: updater.source) { compare() }
    }

    private var summary: String {
        if q.checking { return "Reading paired Switch…" }
        if q.library == nil { return "No live inventory · Showing available metadata" }
        let current = rows.filter { $0.status == .current || $0.status == .local }.count
        let updates = rows.filter { $0.status == .update }.count
        let absent = rows.filter { $0.status == .missing }.count
        let ahead = rows.filter { $0.status == .ahead }.count
        let other = rows.count - current - updates - absent - ahead
        var parts = ["\(current) matched", "\(updates) updates"]
        let covered = q.library?.baseGames.allSatisfy { content.snapshot.listings[$0] != nil } == true
        if absent > 0 || covered { parts.append("\(absent) missing DLC") }
        if ahead > 0 { parts.append("\(ahead) newer than records") }
        if other > 0 { parts.append("\(other) to review") }
        return parts.joined(separator: "  ·  ")
    }

    private var table: some View {
        let visible = rows.filter {
            section.includes($0) && (search.isEmpty || $0.name.localizedCaseInsensitiveContains(search)
                || $0.game.localizedCaseInsensitiveContains(search) || $0.id.titleHex.localizedCaseInsensitiveContains(search))
        }
        return Table(visible) {
            TableColumn("Title") { row in
                VStack(alignment: .leading, spacing: 3) {
                    Text(row.name).lineLimit(1).truncationMode(.middle)
                    Text((row.isDLC ? row.game + "  ·  " : "") + row.id.titleHex)
                        .lineLimit(1).truncationMode(.middle).font(.caption).foregroundStyle(.secondary)
                }.frame(height: 40).help(row.detail)
            }
            TableColumn("Installed") { row in version(row.installed) }.width(74)
            TableColumn("Known") { row in version(row.known).help(row.detail) }.width(74)
            TableColumn("Queued") { row in
                HStack(spacing: 3) {
                    if row.warning { Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange) }
                    version(row.queued.last).foregroundStyle(row.olderQueued ? Color.orange : Color.primary)
                }.help(row.detail)
            }.width(85)
            TableColumn("Status") { row in
                HStack(spacing: 4) {
                    if section == .updates && row.olderQueued && row.status != .update {
                        Image(systemName: "arrow.down.circle").foregroundStyle(.orange)
                        Text("Older in queue").font(.callout)
                    } else {
                        Image(systemName: symbol(row)).foregroundStyle(color(row))
                        Text(row.status.rawValue).font(.callout)
                    }
                }.help(row.detail)
            }.width(151)
        }
        .alternatingRowBackgrounds()
        .overlay {
            if visible.isEmpty {
                if busy { ProgressView("Checking catalog…") }
                else if !search.isEmpty { ContentUnavailableView.search(text: search) }
                else if section == .updates && !rows.isEmpty {
                    ContentUnavailableView("No known updates", systemImage: "arrow.clockwise",
                        description: Text("Check Games and DLC for unverified versions."))
                } else {
                    ContentUnavailableView("No titles to show", systemImage: "books.vertical",
                        description: Text("Add packages or connect your paired Switch and click Check Now."))
                }
            }
        }
    }

    private func version(_ number: UInt32?) -> some View {
        Text(verbatim: number.map { "v" + String($0) } ?? "—").monospacedDigit().font(.callout)
    }

    private func symbol(_ row: ContentRow) -> String {
        switch row.status {
        case .update: return "arrow.up.circle"
        case .current: return "checkmark.circle"
        case .missing, .absent: return "minus.circle"
        default: return "info.circle"
        }
    }

    private func color(_ row: ContentRow) -> Color {
        switch row.status {
        case .update: return .blue
        case .current: return .green
        case .missing, .unknown: return .orange
        default: return .secondary
        }
    }

    private var sources: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Catalog Sources").font(.headline)
            Toggle("Check automatically every 24 hours", isOn: $updater.automatic)
                .disabled(busy)
            Divider()
            ForEach(VersionSource.allCases, id: \.self) { source in
                LabeledContent(source.rawValue) {
                    if let feed = content.snapshot.feeds[source] {
                        Text("\(feed.versions.count.formatted()) · \(feed.checked.formatted(date: .abbreviated, time: .shortened))")
                    } else { Text("No data") }
                }
            }
            LabeledContent("Nintendo eShop (US)", value: "\(content.snapshot.listings.count) cached games")
            Text("Only the highest reported version is shown. Hover over a title for its sources. Recent scene.cat release notes are matched by exact update ID.")
                .font(.caption).foregroundStyle(.secondary)
            if !content.snapshot.failures.isEmpty {
                Text("Unavailable at last check · " + content.snapshot.failures.joined(separator: ", ")).foregroundStyle(.orange)
            }
            if content.saveFailed { Text("Couldn’t save the offline catalog.").foregroundStyle(.orange) }
            Divider()
            LabeledContent("Offline DLC identification", value: "\(updater.catalog?.count.formatted() ?? "0") records")
            if let source = updater.source {
                LabeledContent("TitleDB revision", value: String(source.revision.prefix(7))).help(source.revision)
            }
            LabeledContent("Last checked", value: updater.lastChecked?.formatted(date: .abbreviated, time: .shortened) ?? "Never")
            if let error = updater.error { Text(error).foregroundStyle(.orange) }
            else if let result = updater.result { Text(result).foregroundStyle(.secondary) }
            if !q.entries.isEmpty && q.queueSource != updater.source {
                Text("The open queue keeps its original catalog. Clear it after the transfer to use the update.")
            }
        }.padding(18).frame(width: 380).fixedSize(horizontal: false, vertical: true)
    }
}

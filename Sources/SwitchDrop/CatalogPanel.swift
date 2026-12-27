import SwiftUI

struct CatalogPanel: View {
    @ObservedObject var updater: CatalogUpdater
    @ObservedObject var content: ContentCatalog
    let games: Set<UInt64>
    @State private var showSources = false
    private var checking: Bool { updater.checking || content.checking }
    let queueIsEmpty: Bool
    let queueSource: CatalogSource?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                Image(systemName: "externaldrive.fill")
                    .font(.system(size: 24)).foregroundStyle(.white)
                    .frame(width: 46, height: 46)
                    .background(.blue.gradient, in: RoundedRectangle(cornerRadius: 12))
                VStack(alignment: .leading, spacing: 3) {
                    Text("Content Catalog").font(.title2.bold())
                    if let catalog = updater.catalog {
                        Text("\(catalog.count.formatted()) records available offline").foregroundStyle(.secondary)
                    } else {
                        Text("No offline catalog available").foregroundStyle(.orange)
                    }
                }
                Spacer()
                Button("Catalog sources", systemImage: "info.circle") { showSources.toggle() }
                    .labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(.secondary)
                    .help("Catalog sources")
                    .popover(isPresented: $showSources) { sources }
            }
            Divider()
            LabeledContent("TitleDB revision") {
                if let source = updater.source {
                    Text("\(String(source.revision.prefix(7))) · \(source.published.formatted(date: .abbreviated, time: .omitted))")
                        .help(source.revision)
                } else { Text("Unavailable") }
            }
            LabeledContent("Last checked", value: updater.lastChecked?.formatted(date: .abbreviated, time: .shortened) ?? "Never")
            Toggle("Automatically check for updates", isOn: $updater.automatic)
                .toggleStyle(.switch).disabled(checking)
            Text("SwitchDrop checks for new metadata daily while open. It keeps an offline copy on this Mac. Checking the catalog doesn’t read your Switch.")
                .font(.callout).foregroundStyle(.secondary)
            if let error = updater.error {
                Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
            } else if content.saveFailed {
                Label("Couldn’t save the offline version lists.", systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
            } else if !content.snapshot.failures.isEmpty {
                Label("Some sources are unavailable. Using cached data where available.", systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
            } else if let result = updater.result, !checking {
                Label(result, systemImage: "checkmark.circle.fill").foregroundStyle(.green)
            }
            if !queueIsEmpty && queueSource != updater.source {
                Text("The open queue keeps its original catalog. Clear the list after your transfer to use the update.")
            }
            HStack {
                Button("Check Now") {
                    Task {
                        async let identity: Void = updater.check()
                        await content.refresh(games: games, force: true)
                        await identity
                    }
                }.disabled(checking)
                if checking { ProgressView("Checking…").controlSize(.small) }
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }.padding(24).frame(width: 440).fixedSize(horizontal: false, vertical: true)
    }

    private var sources: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Catalog Sources").font(.headline)
            Text("TitleDB, Ghost Land and nx-versions supply version lists. Check Now also looks up recent scene.cat releases for queued packages.")
            Toggle("Include Nintendo eShop (US)", isOn: $content.storefront).disabled(checking)
            Text("Check Now can send game IDs from your queue to Nintendo for product names.").foregroundStyle(.secondary)
            if !content.snapshot.failures.isEmpty {
                Text("Unavailable · " + content.snapshot.failures.joined(separator: ", ")).foregroundStyle(.orange)
            }
        }.font(.callout).padding(16).frame(width: 320).fixedSize(horizontal: false, vertical: true)
    }
}

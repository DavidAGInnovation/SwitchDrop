import SwiftUI
import AppKit

@main struct SwitchDropApp: App {
    @StateObject private var queue = Queue()
    var body: some Scene {
        Window("SwitchDrop", id: "main") {
            MainWindow(q: queue, updater: queue.updater)
                .frame(minWidth: 620, minHeight: 450)
                .task { await queue.monitor() }
                .interactiveDismissDisabled(queue.sending)
        }
        .defaultSize(width: 780, height: 548)
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Add Packages…", action: queue.choose).keyboardShortcut("o").disabled(queue.busy)
                Button("Install…") { queue.requestConfirmation() }.keyboardShortcut(.return).disabled(!queue.canStart)
                Button("Cancel Transfer", action: queue.cancel).keyboardShortcut(".").disabled(!queue.sending)
            }
            CommandGroup(after: .appInfo) {
                Button("DLC Catalog…") { queue.showCatalog = true }
            }
            CommandGroup(replacing: .help) {
                Button("SwitchDrop Help") { queue.help = true }.keyboardShortcut("?", modifiers: .command)
            }
        }
    }
}

struct MainWindow: View {
    @ObservedObject var q: Queue
    @ObservedObject var updater: CatalogUpdater
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 0) {
            deviceRow
            if q.entries.isEmpty {
                empty
            } else {
                Divider()
                packages
                Divider()
                footer
            }
        }
        .background(.background)
        .contentShape(Rectangle())
        .overlay {
            if hovering {
                RoundedRectangle(cornerRadius: 22).fill(Color.accentColor.opacity(0.06))
                    .strokeBorder(Color.accentColor, lineWidth: 3).padding(6).allowsHitTesting(false)
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard !q.busy, !urls.isEmpty else { return false }
            q.add(urls)
            return true
        } isTargeted: { hovering = $0 && !q.busy }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Add Packages…", systemImage: "plus", action: q.choose)
                    .help("Add packages or folders (⌘O)").disabled(q.busy)
            }
            ToolbarItem(placement: .primaryAction) {
                Menu("More", systemImage: "ellipsis") {
                    Button("DLC Catalog…", systemImage: "externaldrive") { q.showCatalog = true }
                    Button("Check Inventory", systemImage: "arrow.triangle.2.circlepath") { Task { _ = await q.verify() } }
                        .disabled(q.busy || q.entries.isEmpty || !Inventory.paired)
                    Divider()
                    Button("Remove Matches", systemImage: "checkmark.circle") { q.remove(q.matches) }
                        .disabled(q.busy || q.matches.isEmpty)
                    Button("Clear List", systemImage: "xmark.circle") { q.remove(Set(q.entries.map(\.id))) }
                        .disabled(q.busy || q.entries.isEmpty)
                    Divider()
                    Button("SwitchDrop Help", systemImage: "questionmark.circle") { q.help = true }
                }.menuIndicator(.hidden).help("More options")
            }
        }
        .task(id: updater.automatic) { await updater.monitor() }
        .sheet(isPresented: $q.showCatalog) {
            CatalogPanel(updater: updater, queueIsEmpty: q.entries.isEmpty, queueSource: q.queueSource)
        }
        .sheet(isPresented: $q.help) { HelpSheet(updater: updater) }
        .alert("SwitchDrop", isPresented: Binding(get: { q.message != nil }, set: { if !$0 { q.message = nil } })) {
            Button("OK") { q.message = nil }
        } message: { Text(q.message ?? "") }
        .alert("Install \(q.plan.ids.count) \(q.plan.ids.count == 1 ? "package" : "packages")?", isPresented: $q.confirm) {
            Button("Cancel", role: .cancel) {}
            Button("Install") { Task { await q.start() } }.disabled(!q.canStart)
        } message: {
            Text("Make sure the paired Switch is the one connected by USB. Keep Sphaira’s USB install screen open." +
                 (q.matches.isEmpty ? "" : "\n\n\(q.matches.count) already match the paired inventory. Use Remove Matches to leave them out.") +
                 (q.waitingMessage.isEmpty ? "" : "\n\n" + q.waitingMessage) +
                 (q.plannedSignatureWarnings == 0 ? "" : "\n\n\(q.plannedSignatureWarnings) included \(q.plannedSignatureWarnings == 1 ? "package has" : "packages have") a signature warning. Hover over the row for details.") +
                 (q.blocked > 0 ? "\n\nBlocked packages will stay in the list (\(q.blocked) excluded)." : ""))
        }
    }

    var deviceRow: some View {
        HStack(spacing: 12) {
            Image(systemName: "gamecontroller.fill")
                .font(.system(size: 21, weight: .medium)).foregroundStyle(.white)
                .frame(width: 44, height: 44)
                .background(.blue.gradient, in: RoundedRectangle(cornerRadius: 12))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text("Nintendo Switch").font(.headline)
                Text(q.device.hint).foregroundStyle(.secondary).font(.callout)
            }
            Spacer()
            HStack(spacing: 6) {
                Circle().fill(q.device == .sphaira ? Color.green : .secondary).frame(width: 8, height: 8)
                Text(q.device == .sphaira ? "USB connected" : "USB not ready")
                    .font(.callout.weight(.medium))
            }
            Button { q.help = true } label: { Image(systemName: "info.circle").font(.title3) }
                .buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel("How to connect")
                .help("How to connect with Sphaira")
        }.padding(.horizontal, 24).padding(.vertical, 16)
    }

    var empty: some View {
        VStack(spacing: 0) {
            Spacer()
            DropArtwork().scaleEffect(hovering ? 1.08 : 1)
                .animation(reduceMotion ? nil : .spring(duration: 0.3), value: hovering)
                .accessibilityHidden(true)
            Text(hovering ? "Release to add packages" : "Drop packages here")
                .font(.system(size: 25, weight: .bold)).padding(.top, 20)
            Text("Add NSP, NSZ, XCI or XCZ files, or a folder.")
                .foregroundStyle(.secondary).font(.system(size: 14)).padding(.top, 7)
            if q.importing {
                ProgressView("Reading packages…").controlSize(.small).padding(.top, 20)
            } else {
                Button("Choose Files…", action: q.choose)
                    .buttonStyle(.borderedProminent).controlSize(.large).padding(.top, 22)
            }
            Spacer()
            Spacer().frame(height: 18)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.primary.opacity(0.018), in: RoundedRectangle(cornerRadius: 20))
        .overlay(RoundedRectangle(cornerRadius: 20).strokeBorder(.quaternary, style: StrokeStyle(lineWidth: 1.5, dash: [6, 5])))
        .padding(.horizontal, 22).padding(.bottom, 22).padding(.top, 2)
    }

    var packages: some View {
        let waiting = q.waitingIDs
        return Table(q.entries, selection: $q.selection) {
            TableColumn("Package") { item in
                HStack(spacing: 9) {
                    Image(systemName: "shippingbox.fill").foregroundStyle(.blue.gradient).font(.title3)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(item.displayName).lineLimit(1).truncationMode(.middle)
                        Text(item.caption).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }.frame(height: 43).help(item.detail(waiting: waiting.contains(item.id)))
            }.width(min: 200, ideal: 430)
            TableColumn("Size") { item in
                Text(bytes(item.file.size)).monospacedDigit().foregroundStyle(.secondary)
            }.width(87)
            TableColumn("Status") { item in
                HStack(spacing: 6) {
                    let status: Entry.State = waiting.contains(item.id) ? .waiting : item.state
                    if (q.checking && item.signatureWarning != status) || (q.sending && !item.finished && item.closed) {
                        Image(systemName: "clock").foregroundStyle(.secondary)
                        Text(q.checking ? "Checking…" : "Awaiting check").font(.callout)
                        if let warning = item.signatureWarning {
                            Image(systemName: warning.symbol).foregroundStyle(warning.color)
                        }
                    } else {
                        Image(systemName: status.symbol).foregroundStyle(status.color)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(status.rawValue).font(.callout)
                            if let warning = item.signatureWarning, warning != status {
                                Text(warning.rawValue).font(.caption).foregroundStyle(warning.color)
                            }
                        }.lineLimit(1)
                    }
                }.help(item.detail(waiting: waiting.contains(item.id)))
            }.width(165)
        }
        .contextMenu(forSelectionType: UUID.self) { ids in
            if !ids.isEmpty {
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting(q.entries.filter { ids.contains($0.id) }.map(\.file.url)) }
                Button("Remove from List") { q.remove(ids) }.disabled(q.busy)
            }
        }
        .onDeleteCommand { q.remove(q.selection) }
    }

    var footer: some View {
        VStack(alignment: .leading, spacing: 10) {
            if q.sending {
                if let e = q.currentEntry {
                    HStack {
                        Text(e.file.name).truncationMode(.middle).lineLimit(1)
                        Spacer()
                        Text("\(bytes(e.covered)) of \(bytes(e.file.required.count))").monospacedDigit()
                    }.font(.callout)
                    ProgressView(value: Double(e.covered), total: Double(e.file.required.count))
                } else { ProgressView().progressViewStyle(.linear) }
            }
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(q.summary).font(.headline)
                    if q.checking || q.importing {
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.mini)
                            Text(q.checking ? "Checking paired Switch…" : "Reading packages…")
                        }.font(.callout).foregroundStyle(.secondary)
                    } else if q.sending {
                        Text(q.batchStatus).foregroundStyle(.secondary)
                    } else if !q.results.isEmpty {
                        Text(q.results).font(.callout).foregroundStyle(.secondary)
                    } else if q.inventoryOK {
                        Label(q.inventoryInfo, systemImage: "wifi")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if q.sending {
                    Button("Cancel", action: q.cancel).controlSize(.large).disabled(q.stopping)
                } else {
                    if !q.matches.isEmpty {
                        Button("Remove Matches") { q.remove(q.matches) }.disabled(q.busy)
                            .help("Remove matching packages from the list only")
                    } else {
                        Button("Clear List") { q.remove(Set(q.entries.map(\.id))) }.disabled(q.busy)
                    }
                    if !q.pending.isEmpty {
                        Button("Install…") { q.requestConfirmation() }
                            .buttonStyle(.borderedProminent).controlSize(.large).disabled(!q.canStart)
                    }
                }
            }
            if !q.busy && !q.inventoryError.isEmpty {
                Label(q.inventoryError, systemImage: "wifi.exclamationmark")
                    .font(.callout).foregroundStyle(.secondary)
            }
            if !q.busy && !q.waitingMessage.isEmpty {
                Label(q.waitingMessage, systemImage: "clock").font(.callout).foregroundStyle(.secondary)
            }
            if !q.busy && q.signatureWarnings > 0 {
                Label("\(q.signatureWarnings) signature \(q.signatureWarnings == 1 ? "warning" : "warnings"). Hover over a flagged row for details.",
                      systemImage: "exclamationmark.triangle")
                    .font(.callout).foregroundStyle(.orange)
            }
            if !q.busy && q.blocked > 0 {
                Label("\(q.blocked) blocked. Hover over a flagged row for details.",
                      systemImage: "exclamationmark.triangle")
                    .font(.callout).foregroundStyle(.orange)
            }
            if !q.note.isEmpty && !q.sending {
                Text(q.note).font(.callout).foregroundStyle(.secondary)
            }
        }.padding(.horizontal, 22).padding(.vertical, 16)
    }
}

struct DropArtwork: View {
    var body: some View {
        ZStack {
            card(.indigo, .purple).rotationEffect(.degrees(-18)).offset(x: -23, y: 1)
            card(.mint, .teal).rotationEffect(.degrees(18)).offset(x: 23, y: 1)
            card(.cyan, .blue).offset(y: -5)
            Image(systemName: "arrow.down").font(.system(size: 40, weight: .bold, design: .rounded))
                .foregroundStyle(.white).offset(y: -9).shadow(color: .blue.opacity(0.25), radius: 2, y: 2)
            Image(systemName: "tray.fill").resizable().frame(width: 128, height: 49)
                .foregroundStyle(LinearGradient(colors: [Color(red: 0.32, green: 0.68, blue: 1), .blue, .indigo],
                                                 startPoint: .top, endPoint: .bottom))
                .shadow(color: .blue.opacity(0.2), radius: 7, y: 6).offset(y: 38)
        }.frame(width: 160, height: 132)
    }
    func card(_ a: Color, _ b: Color) -> some View {
        RoundedRectangle(cornerRadius: 14)
            .fill(LinearGradient(colors: [a, b], startPoint: .topLeading, endPoint: .bottomTrailing))
            .strokeBorder(.white.opacity(0.45), lineWidth: 1.3).frame(width: 78, height: 100)
            .shadow(color: b.opacity(0.28), radius: 7, y: 4)
    }
}

struct HelpSheet: View {
    @ObservedObject var updater: CatalogUpdater
    @Environment(\.dismiss) var dismiss
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Install with Sphaira").font(.title.bold())
            step("1.circle.fill", "Open USB install", "On your Switch, open Sphaira and choose Y → Menus → Install → USB. If it says Finished, press B and reopen the USB tab.")
            step("2.circle.fill", "Connect your Switch", "Quit other USB transfer apps. Use a USB data cable. A connected device still needs to send Sphaira’s greeting.")
            step("3.circle.fill", "Add packages and install", "Drop files or folders here, or press ⌘O. Click Install and confirm. Check the Installed and Failed counts on your Switch before disconnecting.")
            Divider()
            Text("Switch Control").font(.headline)
            Text("Make sure the paired Switch is the USB console. CNMT header shows the DLC ID declared by the file. TitleDB or the paired Switch can confirm the ID and version. On Switch means the ID and version match the inventory. Sent confirms transfer only. Confirm a mixed batch once. After the game and updates, SwitchDrop checks the exact game edition before sending waiting DLC automatically. Keep Wi-Fi and the USB tab open.").foregroundStyle(.secondary)
            if let catalog = updater.catalog {
                Text("Offline DLC catalog · \(catalog.count.formatted()) entries · More → DLC Catalog").font(.caption).foregroundStyle(.secondary)
            } else {
                Text("DLC catalog unavailable. Choose More → DLC Catalog to check for updates.").foregroundStyle(.orange)
            }
            HStack { Spacer(); Button("Done") { dismiss() }.keyboardShortcut(.defaultAction) }
        }.padding(26).frame(width: 464).fixedSize(horizontal: false, vertical: true)
    }
    func step(_ symbol: String, _ name: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: symbol).font(.title2).foregroundStyle(.blue)
            VStack(alignment: .leading, spacing: 3) {
                Text(name).font(.headline)
                Text(text).foregroundStyle(.secondary)
            }
        }
    }
}

struct CatalogPanel: View {
    @ObservedObject var updater: CatalogUpdater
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
                    Text("DLC Catalog").font(.title2.bold())
                    if let catalog = updater.catalog {
                        Text("\(catalog.count.formatted()) records available offline").foregroundStyle(.secondary)
                    } else {
                        Text("No offline catalog available").foregroundStyle(.orange)
                    }
                }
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
                .toggleStyle(.switch).disabled(updater.checking)
            Text("SwitchDrop checks GitHub daily while open. When the metadata changes, it downloads the TitleDB files and rebuilds the catalog on this Mac. It sends no package names, hashes or inventory to GitHub.")
                .font(.callout).foregroundStyle(.secondary)
            if let error = updater.error {
                Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
            } else if let result = updater.result {
                Label(result, systemImage: "checkmark.circle.fill").foregroundStyle(.green)
            }
            if !queueIsEmpty && queueSource != updater.source {
                Text("The open queue keeps its original catalog. Clear the list after your transfer to use the update.")
            }
            HStack {
                Button("Check Now") { Task { await updater.check() } }
                    .disabled(updater.checking)
                if updater.checking { ProgressView("Checking TitleDB…").controlSize(.small) }
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }.padding(24).frame(width: 440).fixedSize(horizontal: false, vertical: true)
    }
}

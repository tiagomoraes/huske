import HuskeKit
import SwiftUI

// MARK: - conversations

/// One conversation in the list. The engine writes a file per chunk; a person
/// reads a conversation: the contiguous chunks of one session that share a
/// meeting (or none) and an origin. A long ambient session that ran through
/// two meetings is three conversations, not one.
struct TranscriptStretch: Identifiable, Equatable {
    /// Oldest first.
    let entries: [TranscriptEntry]
    let day: String
    let meetingTitle: String?
    let origin: String?

    /// The oldest chunk: stable while the conversation grows.
    var id: URL { entries[0].url }
    var newest: TranscriptEntry { entries[entries.count - 1] }
    var startTime: String { String(entries[0].timeString.prefix(5)) }
    var isFromPhone: Bool { origin == "phone" }

    var title: String {
        if let meetingTitle { return meetingTitle }
        return isFromPhone ? "iPhone recording \(startTime)" : "Recording \(startTime)"
    }

    func contains(_ url: URL) -> Bool { entries.contains { $0.url == url } }
}

enum TranscriptStretches {
    /// Groups each day's entries (newest first, as the store keeps them) into
    /// conversations, newest first.
    static func build(
        _ sections: [(day: String, entries: [TranscriptEntry])],
        glance: (URL) -> TranscriptGlance?
    ) -> [(day: String, stretches: [TranscriptStretch])] {
        sections.compactMap { section in
            var stretches: [TranscriptStretch] = []
            var run: [TranscriptEntry] = []
            var key: (String, String?, String?)?
            func flush() {
                guard !run.isEmpty, let key else { return }
                stretches.append(
                    TranscriptStretch(entries: run, day: section.day, meetingTitle: key.1, origin: key.2))
                run = []
            }
            for entry in section.entries.reversed() {
                let g = glance(entry.url)
                let next = (entry.sessionId8, g?.meetingTitle, g?.origin)
                if let key, key.0 == next.0, key.1 == next.1, key.2 == next.2 {
                    run.append(entry)
                } else {
                    flush()
                    key = next
                    run = [entry]
                }
            }
            flush()
            return stretches.isEmpty ? nil : (section.day, stretches.reversed())
        }
    }
}

// MARK: - pane

struct TranscriptsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.screenRendering) private var screenRendering

    @State private var selection: URL?
    @State private var query = ""
    @State private var searchHits: [TranscriptEntry]?
    @State private var searchTask: Task<Void, Never>?
    @State private var visibleLimit = Self.pageSize
    @State private var glances: [URL: TranscriptGlance] = [:]
    @FocusState private var searchFocused: Bool

    /// The list reads at most this many chunks, growing by the same amount as
    /// the bottom sentinel scrolls into view. The list is lazy already; this
    /// bounds identity diffing and header reads as the folder grows.
    private static let pageSize = 150

    var body: some View {
        HStack(spacing: 0) {
            listColumn
                .frame(width: 316)
            Rectangle()
                .fill(Theme.hairline.opacity(0.75))
                .frame(width: 1)
                .padding(.top, 8)
                .accessibilityHidden(true)
            TranscriptDocumentPane(stretch: selectedStretch)
                // A conversation's own state (version shown, Markdown view);
                // stable while that conversation grows by a chunk.
                .id(selectedStretch?.id)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Theme.canvas, ignoresSafeAreaEdges: .all)
        .modifier(TranscriptSearch(query: $query, focused: $searchFocused, enabled: !screenRendering))
        .onChange(of: query) { _, newValue in
            visibleLimit = Self.pageSize
            scheduleSearch(newValue)
        }
        .onChange(of: model.transcriptSearchFocusRequest) {
            searchFocused = true
        }
        .onAppear {
            model.transcripts.refreshIfStale()
        }
        .task(id: windowURLs) {
            await loadGlances(for: windowURLs)
        }
        .onChange(of: allStretches.map(\.id), initial: true) {
            autoSelectIfNeeded()
        }
    }

    // MARK: data

    private func glance(_ url: URL) -> TranscriptGlance? {
        glances[url] ?? TranscriptGlances.previewSeeds[url.path]
    }

    /// Day sections within the visible window (store order: newest first).
    private var windowSections: [(day: String, entries: [TranscriptEntry])] {
        let source: [(day: String, entries: [TranscriptEntry])]
        if let hits = searchHits {
            var byDay: [(day: String, entries: [TranscriptEntry])] = []
            for hit in hits {
                let day = hit.url.deletingLastPathComponent().lastPathComponent
                if let last = byDay.indices.last, byDay[last].day == day {
                    byDay[last].entries.append(hit)
                } else {
                    byDay.append((day, [hit]))
                }
            }
            source = byDay
        } else {
            source = model.transcripts.days.map { ($0.date, $0.entries) }
        }
        var remaining = visibleLimit
        var out: [(day: String, entries: [TranscriptEntry])] = []
        for section in source {
            guard remaining > 0 else { break }
            let take = Array(section.entries.prefix(remaining))
            out.append((section.day, take))
            remaining -= take.count
        }
        return out
    }

    private var hiddenCount: Int {
        let total = searchHits?.count ?? model.transcripts.totalCount
        return max(0, total - visibleLimit)
    }

    private var windowURLs: [URL] { windowSections.flatMap { $0.entries.map(\.url) } }

    private var groups: [(day: String, stretches: [TranscriptStretch])] {
        TranscriptStretches.build(windowSections, glance: glance)
    }

    private var allStretches: [TranscriptStretch] { groups.flatMap(\.stretches) }

    private var selectedStretch: TranscriptStretch? {
        guard let selection else { return nil }
        return allStretches.first { $0.id == selection || $0.contains(selection) }
    }

    private func loadGlances(for urls: [URL]) async {
        var found: [URL: TranscriptGlance] = [:]
        for url in urls where glances[url] == nil && TranscriptGlances.previewSeeds[url.path] == nil {
            guard !Task.isCancelled else { return }
            if let g = await TranscriptGlances.shared.glance(for: url) { found[url] = g }
            if found.count >= 24 {
                glances.merge(found) { $1 }
                found.removeAll()
            }
        }
        if !found.isEmpty { glances.merge(found) { $1 } }
    }

    /// Keep something selected: the newest conversation on first open, and
    /// the conversation that now holds the selected chunk after a rescan.
    private func autoSelectIfNeeded() {
        if let selection, let match = allStretches.first(where: { $0.contains(selection) }) {
            if match.id != selection { self.selection = match.id }
            return
        }
        selection = allStretches.first?.id
    }

    private func scheduleSearch(_ text: String) {
        searchTask?.cancel()
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else {
            searchHits = nil
            return
        }
        searchTask = Task { [store = model.transcripts] in
            try? await Task.sleep(nanoseconds: 250_000_000) // debounce
            guard !Task.isCancelled else { return }
            let hits = await store.search(trimmed)
            guard !Task.isCancelled else { return }
            searchHits = hits
        }
    }

    // MARK: list

    private var listColumn: some View {
        VStack(alignment: .leading, spacing: 0) {
            PageTitle(searchHits == nil ? "Transcripts" : "Results") {
                listMenu
            }
            .padding(.horizontal, 22)
            .padding(.top, 14)
            .padding(.bottom, 6)

            if let hits = searchHits, hits.isEmpty {
                EmptyState(
                    symbol: "magnifyingglass",
                    title: "No matches",
                    message: "Nothing you recorded says “\(query.trimmingCharacters(in: .whitespaces))”.")
            } else if searchHits == nil && model.transcripts.days.isEmpty {
                EmptyState(
                    symbol: "text.document",
                    title: "No transcripts yet",
                    message: "Each conversation you record shows up here as a document you can read and search.")
            } else {
                list
            }
        }
    }

    @ViewBuilder
    private var listMenu: some View {
        if screenRendering {
            EllipsisStandIn()
        } else {
            listMenuBody
        }
    }

    private var listMenuBody: some View {
        TranscriptListMoreMenu {
            Button("Rescan Folder") { model.transcripts.refresh() }
            Button("Show in Finder") {
                if let root = model.transcripts.root { NSWorkspace.shared.open(root) }
            }
            .disabled(model.transcripts.root == nil)
        }
    }

    private var list: some View {
        let stretches = allStretches
        return ScrollViewReader { proxy in
            PaneScroll {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(groups, id: \.day) { group in
                        ListHeader(Self.dayTitle(group.day))
                            .padding(.horizontal, 22)
                            .padding(.top, 14)
                            .padding(.bottom, 4)
                        ForEach(group.stretches) { stretch in
                            TranscriptListRow(
                                stretch: stretch,
                                glance: glance,
                                selected: selectedStretch?.id == stretch.id
                            ) {
                                selection = stretch.id
                            }
                            .padding(.horizontal, 12)
                            .id(stretch.id)
                        }
                    }
                    if hiddenCount > 0 {
                        loadMoreRow
                    }
                }
                .padding(.bottom, 16)
            }
            .focusable()
            .focusEffectDisabled()
            .onMoveCommand { direction in
                guard !stretches.isEmpty else { return }
                let current = selectedStretch.flatMap { s in stretches.firstIndex { $0.id == s.id } }
                let next: Int
                switch direction {
                case .down: next = current.map { min($0 + 1, stretches.count - 1) } ?? 0
                case .up: next = current.map { max($0 - 1, 0) } ?? 0
                default: return
                }
                selection = stretches[next].id
                withMotion(Theme.easeFast) { proxy.scrollTo(stretches[next].id, anchor: .center) }
            }
        }
    }

    /// Bottom sentinel: opens the next page as it scrolls into view, and stays
    /// clickable so the window can still be opened without a trackpad.
    private var loadMoreRow: some View {
        ShowOlderRow {
            visibleLimit += Self.pageSize
        }
        .padding(.horizontal, 12)
        .help("Show older transcripts")
        // Recreated on each bump so the sentinel re-fires while it stays in
        // view; skipped under ImageRenderer, where every row lays out at once.
        .id(visibleLimit)
        .onAppear {
            guard !screenRendering else { return }
            visibleLimit += Self.pageSize
        }
    }

    static func dayTitle(_ isoDay: String) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        guard let date = formatter.date(from: isoDay) else { return isoDay }
        return dayTitle(date)
    }

    static func dayTitle(_ date: Date) -> String {
        if Calendar.current.isDateInToday(date) { return "Today" }
        if Calendar.current.isDateInYesterday(date) { return "Yesterday" }
        let sameYear = Calendar.current.component(.year, from: date)
            == Calendar.current.component(.year, from: Date())
        return sameYear
            ? date.formatted(.dateTime.weekday(.wide).day().month(.wide))
            : date.formatted(.dateTime.day().month(.wide).year())
    }

    /// "14 min", or "40 s" under a minute.
    static func durationLabel(_ seconds: Int) -> String {
        guard seconds > 0 else { return "" }
        if seconds < 60 { return "\(seconds) s" }
        let minutes = Int((Double(seconds) / 60).rounded())
        if minutes < 60 { return "\(minutes) min" }
        return "\(minutes / 60) h \(minutes % 60) min"
    }
}

/// Search lives in the toolbar, where a Mac app keeps it (`.searchable`).
private struct TranscriptSearch: ViewModifier {
    @Binding var query: String
    var focused: FocusState<Bool>.Binding
    let enabled: Bool

    func body(content: Content) -> some View {
        if enabled {
            if #available(macOS 15.0, *) {
                content
                    .searchable(text: $query, placement: .toolbar, prompt: "Search")
                    .searchFocused(focused)
            } else {
                content
                    .searchable(text: $query, placement: .toolbar, prompt: "Search")
            }
        } else {
            content
        }
    }
}

// MARK: - row

/// "Show Older" at the foot of the list, washed under the pointer like a
/// row. Its hover lives here, so the row recreated on each page starts clean.
private struct ShowOlderRow: View {
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Text("Show Older")
                .font(.ui(12))
                .foregroundStyle(hovering ? Theme.ink2 : Theme.ink3)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .rowWash(selected: false, hovering: hovering)
        }
        .buttonStyle(.plain)
        .pointingCursor(hovering: $hovering)
        .motion(Theme.easeFast, value: hovering)
    }
}

struct TranscriptListRow: View {
    let stretch: TranscriptStretch
    let glance: (URL) -> TranscriptGlance?
    let selected: Bool
    let action: () -> Void

    @State private var hovering = false

    private var duration: Int {
        stretch.entries.reduce(0) { $0 + (glance($1.url)?.durationSeconds ?? 0) }
    }

    private var excerpt: String? {
        stretch.entries.lazy.compactMap { glance($0.url)?.excerpt }.first
    }

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(stretch.title)
                        .font(.ui(13, .medium))
                        .foregroundStyle(Theme.ink)
                        .lineLimit(1)
                    Spacer(minLength: 6)
                    Text(TranscriptsView.durationLabel(duration))
                        .font(.figures(11.5))
                        .foregroundStyle(Theme.ink3)
                }
                if let excerpt {
                    Text("“\(excerpt)”")
                        .font(.reading(13))
                        .foregroundStyle(Theme.ink2)
                        .lineLimit(1)
                        .truncationMode(.tail)
                } else {
                    Text(stretch.startTime)
                        .font(.figures(12))
                        .foregroundStyle(Theme.ink3)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .rowWash(selected: selected, hovering: hovering)
        }
        .buttonStyle(.plain)
        .pointingCursor(hovering: $hovering)
        .motion(Theme.easeFast, value: hovering)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
        .contextMenu {
            Button("Show in Finder") {
                NSWorkspace.shared.activateFileViewerSelecting(stretch.entries.map(\.url))
            }
            Button("Open in Default Editor") {
                stretch.entries.forEach { NSWorkspace.shared.open($0.url) }
            }
            Divider()
            Button("Copy Path") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(
                    stretch.entries.map(\.url.path).joined(separator: "\n"), forType: .string)
            }
        }
    }
}

// MARK: - document

/// The conversation as a document: New York for what was said, who said it
/// and when in the margin, and the few controls floating in glass above.
struct TranscriptDocumentPane: View {
    @Environment(AppModel.self) private var model
    @Environment(\.transcriptPreviewShowsOriginal) private var previewShowsOriginal
    @Environment(\.screenRendering) private var screenRendering

    let stretch: TranscriptStretch?

    /// Offscreen renders run no tasks; their documents come from here, keyed
    /// by path (each transcript and its raw sibling).
    nonisolated(unsafe) static var previewDocuments: [String: TranscriptDocument] = [:]

    @State private var parts: [Part] = []
    @State private var loadedFor: [URL] = []
    @State private var loadFailed = false
    @State private var showOriginal = false
    @State private var showMarkdown = false
    @State private var copied = false
    @State private var copyReset: Task<Void, Never>?

    struct Part: Equatable {
        let url: URL
        let cleaned: TranscriptDocument
        let original: TranscriptDocument?

        /// What the transcriber heard for a cleaned run: the original run at
        /// the same position, else the one with the same time and source.
        func heard(for run: TranscriptRun) -> String? {
            guard let original else { return nil }
            if original.runs.count == cleaned.runs.count,
               let position = cleaned.runs.firstIndex(where: { $0.index == run.index })
            {
                return original.runs[position].text
            }
            return original.runs.first { $0.time == run.time && $0.source == run.source }?.text
        }
    }

    init(stretch: TranscriptStretch?) {
        self.stretch = stretch
        let seeded = Self.seeded(stretch?.entries.map(\.url) ?? [])
        _parts = State(initialValue: seeded ?? [])
        _loadedFor = State(initialValue: seeded == nil ? [] : stretch?.entries.map(\.url) ?? [])
    }

    var body: some View {
        Group {
            if let stretch {
                content(stretch)
            } else {
                EmptyState(symbol: "text.alignleft", title: "Nothing selected")
            }
        }
        .task(id: stretch?.entries.map(\.url) ?? []) {
            await load()
        }
        .toolbar {
            // The document's controls sit in the window toolbar, in its glass.
            if !screenRendering, stretch != nil, !parts.isEmpty {
                ToolbarItemGroup(placement: .automatic) {
                    if hasOriginals {
                        versionPicker
                    }
                    Button {
                        copyText()
                    } label: {
                        Label("Copy Text", systemImage: copied ? "checkmark" : "doc.on.doc")
                    }
                    .help("Copy the text")
                    moreMenuBody
                }
            }
        }
    }

    // MARK: loading

    private var urls: [URL] { stretch?.entries.map(\.url) ?? [] }

    private static func seeded(_ urls: [URL]) -> [Part]? {
        let found = urls.compactMap { url -> Part? in
            guard let doc = Self.previewDocuments[url.path] else { return nil }
            let original = doc.meta.rawTranscript
                .flatMap { TranscriptParser.rawSiblingURL(for: url, rawName: $0) }
                .flatMap { Self.previewDocuments[$0.path] }
            return Part(url: url, cleaned: doc, original: original)
        }
        return found.isEmpty ? nil : found
    }

    private func load() async {
        let wanted = urls
        guard !wanted.isEmpty else { parts = []; return }
        if wanted != loadedFor {
            // A different conversation: start clean. The same one growing
            // (a chunk landed while reading) keeps what is on screen.
            if loadedFor.first != wanted.first {
                parts = []
                showOriginal = false
                showMarkdown = false
            }
            loadFailed = false
        }
        if let seeded = Self.seeded(wanted) {
            parts = seeded
            loadedFor = wanted
            return
        }
        var loaded: [Part] = []
        for url in wanted {
            guard !Task.isCancelled else { return }
            if let existing = parts.first(where: { $0.url == url }) {
                loaded.append(existing)
                continue
            }
            guard let doc = await model.transcripts.loadDocument(at: url) else { continue }
            var original: TranscriptDocument?
            if let raw = doc.meta.rawTranscript,
               let rawURL = TranscriptParser.rawSiblingURL(for: url, rawName: raw),
               FileManager.default.fileExists(atPath: rawURL.path)
            {
                original = await model.transcripts.loadDocument(at: rawURL)
            }
            loaded.append(Part(url: url, cleaned: doc, original: original))
        }
        guard !Task.isCancelled else { return }
        parts = loaded
        loadedFor = wanted
        loadFailed = loaded.isEmpty
    }

    // MARK: content

    private var hasOriginals: Bool { parts.contains { $0.original != nil } }
    private var displayingOriginal: Bool { hasOriginals && (showOriginal || previewShowsOriginal) }

    private func shown(_ part: Part) -> TranscriptDocument {
        displayingOriginal ? (part.original ?? part.cleaned) : part.cleaned
    }

    @ViewBuilder
    private func content(_ stretch: TranscriptStretch) -> some View {
        if loadFailed {
            EmptyState(
                symbol: "exclamationmark.triangle",
                title: "Couldn’t read this transcript",
                message: "The file may have moved. Rescan the folder from the list’s menu.")
        } else if parts.isEmpty {
            ProgressView()
                .controlSize(.small)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ZStack(alignment: .topTrailing) {
                PaneScroll {
                    VStack(alignment: .leading, spacing: 0) {
                        header(stretch)
                        if showMarkdown {
                            markdown
                        } else {
                            runs
                        }
                    }
                    .frame(maxWidth: 700, alignment: .leading)
                    .padding(.leading, 34)
                    .padding(.trailing, 40)
                    .padding(.top, 14)
                    .padding(.bottom, 48)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                // Offscreen renders draw no toolbar; the controls float here.
                if screenRendering {
                    controls
                        .padding(.top, 14)
                        .padding(.trailing, 16)
                }
            }
        }
    }

    private func header(_ stretch: TranscriptStretch) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(stretch.title)
                .font(.ui(24, .semibold))
                .kerning(-0.35)
                .foregroundStyle(Theme.ink)
                .textSelection(.enabled)
                .padding(.trailing, screenRendering ? 170 : 0) // clear of the floating controls
            Text(metaLine(stretch))
                .font(.ui(13))
                .foregroundStyle(Theme.ink2)
            if let note = provenance {
                Text(note)
                    .font(.ui(12))
                    .foregroundStyle(Theme.ink3)
                    .padding(.top, 2)
            }
        }
        .padding(.bottom, 26)
    }

    /// "Today, 10:02 · 14 min · Ana, Marta and you".
    private func metaLine(_ stretch: TranscriptStretch) -> String {
        var parts: [String] = []
        parts.append("\(TranscriptsView.dayTitle(stretch.day)), \(stretch.startTime)")
        let seconds = self.parts.reduce(0.0) { total, part in
            let meta = part.cleaned.meta
            return total + (meta.durationActualSeconds > 0 ? meta.durationActualSeconds : Double(meta.durationSeconds))
        }
        let duration = TranscriptsView.durationLabel(Int(seconds.rounded()))
        if !duration.isEmpty { parts.append(duration) }
        if stretch.isFromPhone { parts.append("iPhone") }
        let people = Self.people(in: self.parts.map(\.cleaned))
        if !people.isEmpty { parts.append(people) }
        return parts.joined(separator: " · ")
    }

    /// Who spoke, from the call names and the invite list, with "you" last.
    static func people(in documents: [TranscriptDocument]) -> String {
        var names: [String] = []
        var heardYou = false
        for doc in documents {
            for run in doc.runs {
                if run.source == .mic { heardYou = true }
                if let speaker = run.speaker, !names.contains(speaker) { names.append(speaker) }
            }
        }
        if names.isEmpty, let attendees = documents.first?.meta.meetingAttendees {
            names = attendees
        }
        let firstNames = names.map { $0.split(separator: " ").first.map(String.init) ?? $0 }
        var all = firstNames
        if heardYou && !all.isEmpty { all.append("you") }
        switch all.count {
        case 0: return ""
        case 1: return all[0]
        case 2...4: return all.dropLast().joined(separator: ", ") + " and " + all[all.count - 1]
        default: return all.prefix(3).joined(separator: ", ") + " and \(all.count - 3) others"
        }
    }

    /// Who cleaned the text up, or that this is what was actually heard.
    private var provenance: String? {
        guard let by = parts.lazy.compactMap({ $0.cleaned.meta.postprocessedBy }).first else { return nil }
        return displayingOriginal
            ? "What the transcriber heard, before cleanup."
            : "Cleaned up with \(CleanupWords.provenance(postprocessedBy: by)). The original is kept."
    }

    private var startSeconds: Int? {
        parts.lazy.compactMap { shown($0).runs.first.flatMap { Self.seconds($0.time) } }.first
    }

    private var runs: some View {
        let origin = startSeconds
        let marking = !displayingOriginal
        let all = parts.flatMap { part in
            shown(part).runs.map { (part.url, $0, marking ? part.heard(for: $0) : nil) }
        }
        return LazyVStack(alignment: .leading, spacing: 22) {
            if all.isEmpty {
                Text("No speech in this recording.")
                    .font(.reading(16))
                    .foregroundStyle(Theme.ink3)
            }
            ForEach(Array(all.enumerated()), id: \.offset) { _, item in
                TranscriptRunView(run: item.1, origin: origin, heard: item.2)
            }
        }
    }

    private var markdown: some View {
        Text(parts.map { shown($0).rawBody }.joined(separator: "\n\n"))
            .font(.code(12))
            .foregroundStyle(Theme.ink)
            .lineSpacing(3)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: controls

    private var controls: some View {
        GlassGroup(spacing: 8) {
            HStack(spacing: 8) {
                if hasOriginals {
                    SegmentedStandIn(options: ["Original", "Cleaned"], selected: displayingOriginal ? 0 : 1)
                }
                HStack(spacing: 0) {
                    IconButton(
                        symbol: copied ? "checkmark" : "doc.on.doc",
                        help: "Copy the text"
                    ) { copyText() }
                    moreMenu
                }
                .padding(.horizontal, 3)
                .glassCapsule()
            }
        }
    }

    /// Original first: the order things happened, heard then cleaned.
    private var versionPicker: some View {
        Picker("Version", selection: Binding(
            get: { displayingOriginal },
            set: { showOriginal = $0 })
        ) {
            Text("Original").tag(true)
            Text("Cleaned").tag(false)
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .fixedSize()
        .help("Switch between what the transcriber heard and the cleaned-up text")
    }

    @ViewBuilder
    private var moreMenu: some View {
        if screenRendering {
            EllipsisStandIn()
        } else {
            moreMenuBody
        }
    }

    private var moreMenuBody: some View {
        Menu {
            Toggle("Show Markdown", isOn: $showMarkdown)
            Divider()
            Button("Show in Finder") {
                NSWorkspace.shared.activateFileViewerSelecting(parts.map(\.url))
            }
            Button("Open in Default Editor") {
                parts.forEach { NSWorkspace.shared.open($0.url) }
            }
        } label: {
            Label("More", systemImage: "ellipsis")
        }
        .menuIndicator(.hidden)
        .help("More")
    }

    private func copyText() {
        let text = parts.flatMap { shown($0).runs }.map { run in
            let who = TranscriptRunView.speakerLabel(run)
            return who.isEmpty ? run.text : "\(who): \(run.text)"
        }.joined(separator: "\n\n")
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        copied = true
        copyReset?.cancel()
        copyReset = Task {
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            guard !Task.isCancelled else { return }
            copied = false
        }
    }

    /// "HH:MM:SS" → seconds since midnight.
    static func seconds(_ hms: String) -> Int? {
        let parts = hms.split(separator: ":").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return parts[0] * 3600 + parts[1] * 60 + parts[2]
    }
}

/// One turn: when (from the start of the conversation) in the margin, who
/// above, what was said in New York.
struct TranscriptRunView: View {
    let run: TranscriptRun
    /// Seconds since midnight of the conversation's first line.
    let origin: Int?
    /// What the transcriber heard, when this is cleaned-up text: the words
    /// the cleanup changed get a thin underline, and hovering shows this.
    var heard: String?

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 18) {
            Text(timecode)
                .font(.figures(11.5))
                .foregroundStyle(Theme.ink3)
                .frame(width: 42, alignment: .trailing)
                .help(run.time)
            VStack(alignment: .leading, spacing: 4) {
                let who = Self.speakerLabel(run)
                if !who.isEmpty {
                    Text(who)
                        .font(.ui(12, .semibold))
                        .foregroundStyle(run.source == .micEcho ? Theme.ink3 : Theme.ink2)
                }
                let marked = markedText
                Text(marked.text)
                    .font(.reading(16))
                    .foregroundStyle(run.source == .micEcho ? Theme.ink3 : Theme.ink)
                    .lineSpacing(6)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .help(marked.changed ? "Heard: \(heard ?? "")" : "")
            }
        }
    }

    /// The run's text with the cleanup's changes underlined.
    private var markedText: (text: AttributedString, changed: Bool) {
        var text = AttributedString(run.text)
        guard let heard else { return (text, false) }
        let spans = CleanupDiff.changedSpans(cleaned: run.text, heard: heard)
        guard !spans.isEmpty else { return (text, false) }
        for span in spans {
            guard let lower = AttributedString.Index(span.lowerBound, within: text),
                  let upper = AttributedString.Index(span.upperBound, within: text)
            else { continue }
            text[lower..<upper].underlineStyle = Text.LineStyle(pattern: .dot, color: Theme.ink3)
        }
        return (text, true)
    }

    private var timecode: String {
        guard let origin, let at = TranscriptDocumentPane.seconds(run.time) else {
            return String(run.time.prefix(5))
        }
        var delta = at - origin
        if delta < 0 { delta += 86_400 } // past midnight
        let h = delta / 3600, m = (delta % 3600) / 60, s = delta % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%02d:%02d", m, s)
    }

    /// The name the call app showed; "You" for the microphone; "Echo" for a
    /// line the speakers played back into the mic.
    static func speakerLabel(_ run: TranscriptRun) -> String {
        if let speaker = run.speaker { return speaker }
        switch run.source {
        case .mic: return "You"
        case .system: return "Remote"
        case .micEcho: return "Echo"
        case .unknown: return ""
        }
    }
}

/// An ellipsis menu as ImageRenderer can draw it (menus are AppKit).
struct EllipsisStandIn: View {
    var body: some View {
        Image(systemName: "ellipsis")
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(Theme.ink2)
            .frame(width: 28, height: 28)
    }
}

/// Ellipsis menu with the same hover wash as `IconButton`.
private struct TranscriptListMoreMenu<Items: View>: View {
    @ViewBuilder var items: Items
    @State private var hovering = false

    var body: some View {
        Menu {
            items
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(hovering ? Theme.ink : Theme.ink2)
                .frame(width: 28, height: 28)
                .background(
                    RoundedRectangle(cornerRadius: Theme.radiusSM + 1, style: .continuous)
                        .fill(hovering ? Theme.selection : Color.clear)
                )
                .contentShape(RoundedRectangle(cornerRadius: Theme.radiusSM + 1, style: .continuous))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .pointingCursor(hovering: $hovering)
        .motion(Theme.easeFast, value: hovering)
        .help("Transcripts folder")
    }
}

/// A two-way segmented control as ImageRenderer can draw it.
struct SegmentedStandIn: View {
    let options: [String]
    let selected: Int

    var body: some View {
        HStack(spacing: 2) {
            ForEach(Array(options.enumerated()), id: \.offset) { index, option in
                Text(option)
                    .font(.ui(12, .medium))
                    .foregroundStyle(index == selected ? Theme.ink : Theme.ink2)
                    .padding(.horizontal, 10)
                    .frame(height: 22)
                    .background(
                        Capsule().fill(index == selected ? Theme.raised : Color.clear)
                            .shadow(color: .black.opacity(index == selected ? 0.08 : 0), radius: 1, y: 0.5))
            }
        }
        .padding(3)
        .background(Capsule().fill(Theme.well))
    }
}

// MARK: - render support

/// Lets the offscreen renderer draw a cleaned-up transcript with its original
/// showing (`Huske --render-screens`).
private struct TranscriptPreviewShowsOriginalKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var transcriptPreviewShowsOriginal: Bool {
        get { self[TranscriptPreviewShowsOriginalKey.self] }
        set { self[TranscriptPreviewShowsOriginalKey.self] = newValue }
    }
}

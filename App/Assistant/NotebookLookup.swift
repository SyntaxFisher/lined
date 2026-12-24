import LinedAssistant
import LinedModel
import LinedRendering

/// What the AI gets to see of an open notebook, always with everything that was drawn so far.
extension NotebookSession {
    private enum Limits {
        static let pagesAtOnce = 4
        static let matches = 12
        /// Enough for nearly every notebook, and few enough to stay cheap.
        static let summaries = 400
    }

    func conversation(about passage: CircledPassage, notebookTitle: String) async -> AssistantConversation? {
        reportPendingInk()
        guard let index = document.index(of: passage.pageID), let page = await picture(ofPageAt: index),
              let region = await PagePictureForAI.jpeg(
                  of: passage.region, pageSize: pages[index].size.cgSize,
                  background: backgroundRenderer(for: pages[index], appearance: .light), drawing: await drawing(of: passage.pageID)
              )
        else { return nil }
        return AssistantConversation(
            notebookTitle: notebookTitle, pageCount: pages.count, summaries: await summaries(around: index), region: region, page: page
        )
    }

    /// What is known about the pages, or about those closest to the given one in a very long notebook.
    private func summaries(around index: Int) async -> [AssistantPageSummary] {
        let texts = await summaries()
        return zip(1..., pages)
            .compactMap { number, page in texts[page.id].map { AssistantPageSummary(page: number, text: $0) } }
            .sorted { abs($0.page - 1 - index) < abs($1.page - 1 - index) }
            .prefix(Limits.summaries)
            .sorted { $0.page < $1.page }
    }

    func lookUp(_ call: AssistantCall) async -> AssistantCallResult {
        switch call.request {
        case .viewPages(let numbers): await view(numbers, for: call)
        case .search(let query): AssistantCallResult(call: call, text: await search(for: query))
        case .unknown: AssistantCallResult(call: call, text: "This call is not possible. Check its name and input.")
        }
    }

    private func view(_ numbers: [Int], for call: AssistantCall) async -> AssistantCallResult {
        reportPendingInk()
        var found: [AssistantPage] = []
        for number in numbers.prefix(Limits.pagesAtOnce) where pages.indices.contains(number - 1) {
            if let page = await picture(ofPageAt: number - 1) { found.append(page) }
        }
        let missing = numbers.filter { number in !found.contains { $0.page == number } }
        let note = missing.isEmpty ? "" : """
            Not shown: \(missing.map(String.init).joined(separator: ", ")). The notebook has pages 1 to \(pages.count), \
            and at most \(Limits.pagesAtOnce) are shown at once.
            """
        return AssistantCallResult(call: call, text: note, pages: found)
    }

    private func picture(ofPageAt index: Int) async -> AssistantPage? {
        let page = pages[index]
        return await PagePictureForAI.jpeg(
            pageSize: page.size.cgSize, background: backgroundRenderer(for: page, appearance: .light), drawing: await drawing(of: page.id)
        ).map { AssistantPage(page: index + 1, picture: $0) }
    }

    private func search(for query: String) async -> String {
        // The pages may change while the search runs, so it keeps to those of its start.
        let pages = pages
        var numbers: [PDFSource.ID: [Int: [Int]]] = [:]
        var unsearched: [Int] = []
        let summaries = await summaries()
        for (number, page) in zip(1..., pages) {
            if case .pdf(let source, let pageIndex) = page.background {
                numbers[source, default: [:]][pageIndex, default: []].append(number)
            } else if summaries[page.id] == nil {
                unsearched.append(number)
            }
        }
        var lines: [String] = []
        var printed: Set<Int> = []
        for (source, places) in numbers {
            for match in await pdfSources[source]?.pages(containing: query) ?? [] {
                for number in places[match.pageIndex] ?? [] {
                    lines.append("Page \(number): \(match.excerpt)")
                    printed.insert(number)
                }
            }
        }
        let words = query.split(whereSeparator: \.isWhitespace)
        for (number, page) in zip(1..., pages) where !printed.contains(number) {
            guard let summary = summaries[page.id], !words.isEmpty, words.allSatisfy(summary.localizedStandardContains) else { continue }
            lines.append("Page \(number), from its summary: \(summary)")
        }
        var answer = lines.isEmpty ? ["Nothing matches."] : Array(lines.prefix(Limits.matches))
        if lines.count > Limits.matches {
            answer.append("\(lines.count - Limits.matches) more pages match. Search for something narrower to see them.")
        }
        if !unsearched.isEmpty {
            answer.append("Handwritten pages without a summary, which are not searched: \(PageRanges.description(of: unsearched)).")
        }
        return answer.joined(separator: "\n")
    }
}

/// Writes page numbers in ascending order with their runs drawn together, such as "1-3, 7".
nonisolated enum PageRanges {
    static func description(of numbers: [Int]) -> String {
        var runs: [ClosedRange<Int>] = []
        for number in numbers {
            if let last = runs.last, last.upperBound + 1 == number {
                runs[runs.count - 1] = last.lowerBound...number
            } else {
                runs.append(number...number)
            }
        }
        return runs.map { $0.count == 1 ? "\($0.lowerBound)" : "\($0.lowerBound)-\($0.upperBound)" }.joined(separator: ", ")
    }
}

import Foundation

/// Synthetic contract data shared by --render, pixel selftests and the standalone (dry-run only) preview.
extension Renderer {
    static func pixelScene(_ base: Snapshot, _ states: [ThreadStrip.Status], round: Int = 0) -> Snapshot {
        var scene = Snapshot.empty
        scene.now = base.now
        scene.rev = base.rev
        scene.state.lang = base.state.lang
        let titles = ["Собрать приложение", "Проверить макет", "Сверить перевод", "Обновить справку"]
        let project = ProjectRef(id: "pixel", name: "Домовой", mark: 3)
        for (index, state) in states.enumerated() {
            guard var family = base.families.first(where: { $0.state == .running && $0.members.isEmpty }) else { break }
            family.id = String(format: "pixel_%03d", index)
            family.rank = index
            family.title = Title(text: index < titles.count ? titles[index] : "Задача \(index + 1)")
            family.project = project
            family.since = scene.now
            family.pinned = false
            family.background = nil
            family.context = nil
            family.queued = 0
            family.now = nil
            family.unread = false
            family.requestIds = []
            switch state {
            case .working:
                family.now = NowLine(verb: .think)
                scene.counts.working += 1
            case .request:
                guard var request = base.requests.first(where: { $0.kind == .question }) else { continue }
                request.id = "question_\(round)_\(index)"
                request.familyId = family.id
                request.threadId = family.id
                request.title = family.title
                request.breadcrumb = []
                request.createdAt = scene.now
                request.expiresAt = nil
                request.project = project
                if request.question?.questions.isEmpty == false {
                    request.question?.questions[0].prompt = "Проверить тёмную тему?"
                    request.question?.questions[0].options = [QuestionOption(label: "Да", value: "yes"),
                                                              QuestionOption(label: "Нет", value: "no")]
                }
                family.state = .needs
                family.lane = .needs
                family.requestIds = [request.id]
                scene.requests.append(request)
                scene.counts.requests += 1
            case .failed:
                family.state = .failed
                family.lane = .needs
                family.unread = true
                family.error = base.families.first { $0.state == .failed }?.error
                family.error?.rateLimit = nil
                family.error?.text = "Не найден файл значка."
                scene.counts.failed += 1
            case .done:
                family.state = .done
                family.lane = .done
                family.unread = true
                family.result = base.families.first { $0.state == .done }?.result
                family.result?.line = "Макет проверен. Всё на месте."
                scene.counts.done += 1
            }
            scene.families.append(family)
        }
        let c = scene.counts
        scene.counts.lanes = Lanes(all: states.count, needs: c.requests + c.failed, working: c.working, done: c.done)
        if c.requests > 0 { scene.ears.left = .needs(glyph: .question, count: c.requests) }
        else if c.failed > 0 { scene.ears.left = .failed(count: c.failed) }
        else if c.done > 0 { scene.ears.left = .done(count: c.done) }
        if c.working > 0 { scene.ears.right = .work(count: c.working, progress: nil) }
        return scene
    }

    static func pixelVariants(resting: Presentation) -> [Variant] {
        let mixed: [ThreadStrip.Status] = [.working, .request, .failed, .done]
        func sample(_ name: String, _ states: [ThreadStrip.Status], elapsed: TimeInterval? = nil,
                    peek: Bool = false, reduced: Bool = false, quiet: Bool = false) -> Variant {
            Variant(slug: "pixel-" + name, mode: peek ? .peek : resting, edit: {
                $0 = pixelScene($0, states)
                $0.ears.quiet = quiet
            }, accessibility: StageAccessibility(reduceMotion: reduced), elapsed: elapsed,
                    pointed: peek ? "pixel_001" : nil)
        }
        return [
            sample("idle", []), sample("one", [.working]), sample("two", [.working, .working]),
            sample("question", [.working, .request]), sample("failure", [.failed, .request]),
            sample("ready", [.failed, .done]), sample("three", Array(mixed.prefix(3))), sample("four", mixed),
            sample("error", [.working, .failed]), sample("error-shake", [.working, .failed], elapsed: 0.08),
            sample("complete", [.working, .done]), sample("complete-drawing", [.working, .done], elapsed: 0.16),
            sample("many", Array(repeating: .working, count: 60)), sample("peek", mixed, peek: true),
            sample("crouch", mixed, elapsed: 0.03), sample("jump", mixed, elapsed: 0.22),
            sample("land", mixed, elapsed: 0.4), sample("quiet", mixed, elapsed: 0.22, quiet: true),
            sample("reduced", mixed, elapsed: 0.22, reduced: true),
        ]
    }
}

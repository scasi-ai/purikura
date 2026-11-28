import Foundation

public enum EditorOperation: Equatable, Sendable {
    case setLook(Look, slot: Int?)
    case putCaption(String)
    case editCaption(UUID, String)
    case setTheme(Theme)
    /// Face retouch strength for the whole strip; 0 turns it off.
    case retouch(Double)
    case move(UUID, Point)
    case scale(UUID, Double)
    case rotate(UUID, Double)
    case reorder(UUID, Int)
    case restyle(UUID, ObjectStyle)
    case replaceAsset(UUID, MediaReference)
    case mute(Int)
    case unmute(Int)
    case trim(Int, Double?)
    case compare
    case undo
    case redo

    public var layerTarget: UUID? {
        switch self {
        case let .editCaption(id, _), let .move(id, _), let .scale(id, _), let .rotate(id, _),
             let .reorder(id, _), let .restyle(id, _), let .replaceAsset(id, _):
            return id
        default:
            return nil
        }
    }

    public var mediaSlot: Int? {
        switch self {
        case let .mute(slot), let .unmute(slot), let .trim(slot, _): slot
        default: nil
        }
    }
}

public enum EditorInterpretation: Equatable, Sendable {
    case proposal([EditorOperation])
    case selectLayer
    case quoteCaption
    case unsupported
}

public enum ObjectStyle: String, Codable, CaseIterable, Identifiable, Sendable {
    case original, sketch, anime, clipArt, manga, clay, depthEffect
    public var id: String { rawValue }
}

public enum EditingAgent {
    public static func interpret(
        _ input: String, project: Project, selectedLayer: UUID?, selectedRoomTake: SharedTake? = nil
    ) -> EditorInterpretation {
        let command = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !command.isEmpty, command.count <= 800 else { return .unsupported }
        let (plain, quote) = removeQuotedContent(command)
        let normalized = plain.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: .current)
            .lowercased()
        let words = normalized.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
        func match(_ options: [String]) -> Bool {
            options.contains { term in
                term.unicodeScalars.allSatisfy(\.isASCII) && !term.contains(" ") ? words.contains(term) : normalized.contains(term)
            }
        }
        if match(["send", "publish", "delete", "invite", "share", "upload", "grant", "公開", "送信", "削除", "招待",
                  "게시", "공유", "삭제", "전송", "초대", "허용"]) {
            return .unsupported
        }
        if match(["undo", "取り消", "元に戻", "실행 취소", "되돌려"]) { return .proposal([.undo]) }
        if match(["redo", "やり直", "다시 실행"]) { return .proposal([.redo]) }
        if match(["compare", "比較", "비교"]) { return .proposal([.compare]) }
        if match(["no retouch", "remove retouch", "retouch off", "レタッチなし", "補正なし", "보정 끄기", "보정 없이"]) {
            return .proposal([.retouch(0)])
        }
        if match(["brighten my face", "brighten face", "brighter face", "face brighter", "retouch",
                  "顔を明るく", "顔明るく", "顔をきれい", "얼굴 밝게", "얼굴을 밝게", "얼굴 보정"]) {
            return .proposal([.retouch(0.6)])
        }

        var operations: [EditorOperation] = []
        let explicitFrame = frameIndex(normalized)
        let frame = explicitFrame ?? selectedRoomTake?.slot
        let requestedLook = [
            (Look.y2k, ["y2k", "グロウ", "글로우"]),
            (.natural, ["natural", "ナチュラル", "내추럴", "자연스럽"]),
            (.film, ["film", "フィルム", "필름"]),
            (.original, ["original", "オリジナル", "原本", "원본", "색 보정 초기화"]),
        ].first { match($0.1) }?.0
        if let requestedLook { operations.append(.setLook(requestedLook, slot: explicitFrame)) }
        let requestedTheme = [
            (Theme.christmas, ["christmas", "クリスマス", "크리스마스"]),
            (.winter, ["winter", "冬のホリデー", "겨울"]),
            (.newYear, ["new year", "お正月", "일본 정월", "새해"]),
        ].first { match($0.1) }?.0
        if let requestedTheme { operations.append(.setTheme(requestedTheme)) }
        if match(["caption", "キャプション", "字幕", "캡션", "자막"]) {
            guard let quote, !quote.isEmpty, quote.count <= 200 else { return .quoteCaption }
            if match(["change", "edit", "replace", "update", "変更", "書き換", "変えて", "바꿔", "변경", "수정"]) {
                guard let selectedLayer,
                      let layer = project.design.layers.first(where: { $0.id == selectedLayer && !$0.locked }),
                      case .text = layer.content else { return .selectLayer }
                operations.append(.editCaption(selectedLayer, quote))
            } else {
                operations.append(.putCaption(quote))
            }
        }
        if let frame, match(["unmute", "音を入", "ミュート解除", "ミュートを解除", "소리 켜", "음소거 해제"]) { operations.append(.unmute(frame)) }
        else if let frame, match(["mute", "ミュート", "音を消", "음소거", "소리 없"]) { operations.append(.mute(frame)) }
        let restoreDuration = match(["full length", "全長に戻", "トリムを解除", "전체 길이", "트리밍 해제"])
        if restoreDuration || match(["trim", "トリム", "トリミング", "切り詰", "잘라", "자르"]) {
            guard let frame, project.slots.indices.contains(frame) else { return .unsupported }
            let take = project.slots[frame].shot
            guard frame == selectedRoomTake?.slot || take?.motion != nil || take?.sound != nil else { return .unsupported }
            if restoreDuration { operations.append(.trim(frame, nil)) }
            else if let duration = durationValue(normalized) {
                let maximum = selectedRoomTake?.kind == "voice" ? 6.0 : 4.0
                operations.append(.trim(frame, min(maximum, max(0.4, duration))))
            } else { return .unsupported }
        }

        let smaller = match(["smaller", "shrink", "小さ", "작게", "줄여"])
        let bigger = match(["bigger", "larger", "enlarge", "大き", "크게", "키워"])
        let rotation = match(["rotate", "turn clockwise", "回転", "돌려", "회전"])
        let behind = match(["behind", "backward", "背面", "後ろ", "뒤로"])
        let inFront = match(["front", "forward", "前面", "手前", "앞으로"])
        let above = match(["above", "higher", "move up", "raise", "上に", "上へ", "위에", "위로", "올려"])
        let below = match(["below", "lower", "move down", "下に", "下へ", "아래", "내려"])
        let left = match(["left", "左に", "왼쪽"])
        let right = match(["right", "右に", "오른쪽"])
        let move = above || below || left || right
        let style = [
            (ObjectStyle.anime, ["anime", "アニメ", "애니메이션풍", "애니"]),
            (.sketch, ["sketch", "スケッチ", "스케치"]),
            (.clipArt, ["clip art", "クリップアート", "클립 아트"]),
            (.manga, ["manga ink", "マンガインク", "만화 잉크"]),
            (.clay, ["clay", "クレイ", "클레이"]),
        ].first { match($0.1) }?.0
        if smaller || bigger || rotation || behind || inFront || move || style != nil {
            let glyphs = [
                ("★", ["star", "星", "별"]), ("♥", ["heart", "ハート", "하트"]),
                ("✦", ["sparkle", "きらめき", "반짝이"]), ("✿", ["flower", "花", "꽃"]),
            ].filter { match($0.1) }.map { $0.0 }
            var targetID = selectedLayer
            if !glyphs.isEmpty {
                guard glyphs.count == 1 else { return .selectLayer }
                let candidates = project.design.layers.filter { !$0.locked && $0.content == .sticker(glyphs[0]) }
                if !candidates.contains(where: { $0.id == selectedLayer }) {
                    guard candidates.count == 1 else { return .selectLayer }
                    targetID = candidates[0].id
                }
            }
            guard let target = project.design.layers.first(where: { $0.id == targetID && !$0.locked }) else { return .selectLayer }
            let selectedLayer = target.id
            if let style {
                switch target.content {
                case .sticker, .image: operations.append(.restyle(selectedLayer, style))
                default: return .unsupported
                }
            }
            if smaller || bigger {
                let relative = numericValue(normalized, suffix: "%").map { min(0.9, $0 / 100) } ?? 0.18
                let next = target.transform.scale * (smaller ? 1 - relative : 1 + relative)
                operations.append(.scale(selectedLayer, min(5, max(0.1, next))))
            }
            if rotation {
                let angle = numericValue(normalized, suffix: "°") ?? numericValue(normalized, suffix: "度") ?? 15
                let sign = match(["counterclockwise", "反時計", "반시계"]) ? -1.0 : 1.0
                let next = target.transform.rotation + min(180, angle) * sign
                operations.append(.rotate(selectedLayer, min(360, max(-360, next))))
            }
            if behind || inFront {
                operations.append(.reorder(selectedLayer, target.transform.z + (behind ? -1 : 1)))
            }
            if move {
                var position = target.transform.position
                if let frame, above || below {
                    let box = project.design.layout.slots[frame]
                    position.x = box.x + box.width / 2
                    position.y = above ? box.y - 0.045 : box.y + box.height + 0.045
                } else {
                    if above { position.y -= 0.08 }
                    if below { position.y += 0.08 }
                    if left { position.x -= 0.08 }
                    if right { position.x += 0.08 }
                }
                position.x = min(1, max(0, position.x))
                position.y = min(1, max(0, position.y))
                operations.append(.move(selectedLayer, position))
            }
        }
        return operations.isEmpty ? .unsupported : .proposal(operations)
    }

    public static func apply(_ operations: [EditorOperation], to project: Project) throws -> Project {
        var draft = project
        for operation in operations {
            switch operation {
            case let .setLook(look, slot):
                if let slot, draft.slots.indices.contains(slot) {
                    let id = draft.slots[slot].id
                    var recipe = draft.recipe(for: id)
                    recipe.look.style = look
                    draft.design.frames[id] = recipe
                } else {
                    draft.design.look.style = look
                    for key in draft.design.frames.keys { draft.design.frames[key]?.look.style = look }
                }
            case let .putCaption(text):
                draft.design.layers.append(Layer(content: .text(text)))
            case let .editCaption(id, text):
                guard let index = draft.design.layers.firstIndex(where: { $0.id == id && !$0.locked }),
                      case .text = draft.design.layers[index].content else { throw ProjectError.invalidManifest }
                draft.design.layers[index].content = .text(text)
            case let .setTheme(theme):
                draft.design.theme = ThemeReference(theme: theme)
            case let .retouch(amount):
                draft.design.retouch = amount <= 0 ? nil : min(1, amount)
            case let .move(layer, point):
                try update(layer, in: &draft) { $0.position = point }
            case let .scale(layer, value):
                try update(layer, in: &draft) { $0.scale = value }
            case let .rotate(layer, value):
                try update(layer, in: &draft) { $0.rotation = value }
            case let .reorder(layer, depth):
                try update(layer, in: &draft) { $0.z = depth }
            case let .replaceAsset(id, reference):
                guard let index = draft.design.layers.firstIndex(where: { $0.id == id && !$0.locked }) else {
                    throw ProjectError.invalidManifest
                }
                draft.design.layers[index].content = .image(reference)
            case .restyle:
                throw ProjectError.invalidManifest
            case let .mute(slot), let .unmute(slot):
                guard draft.slots.indices.contains(slot) else { throw ProjectError.unknownSlot }
                guard let take = draft.slots[slot].shot, take.motion != nil || take.sound != nil else {
                    throw ProjectError.invalidManifest
                }
                let id = draft.slots[slot].id
                var plan = draft.mediaPlan ?? MediaPlan()
                if case .mute = operation { plan.audibleSlots.remove(id) }
                else { plan.audibleSlots.insert(id) }
                draft.mediaPlan = plan
            case let .trim(slot, duration):
                guard draft.slots.indices.contains(slot), let take = draft.slots[slot].shot,
                      take.motion != nil || take.sound != nil,
                      duration.map({ (0.4...4).contains($0) }) ?? true else { throw ProjectError.invalidManifest }
                var plan = draft.mediaPlan ?? MediaPlan()
                var lengths = plan.clipDurations ?? [:]
                lengths[draft.slots[slot].id] = duration
                plan.clipDurations = lengths.isEmpty ? nil : lengths
                draft.mediaPlan = plan
            case .compare, .undo, .redo:
                break
            }
        }
        try draft.validate()
        return draft
    }

    private static func update(_ id: UUID, in project: inout Project, edit: (inout LayerTransform) -> Void) throws {
        guard let layer = project.design.layers.firstIndex(where: { $0.id == id && !$0.locked }) else {
            throw ProjectError.invalidManifest
        }
        edit(&project.design.layers[layer].transform)
    }

    private static func frameIndex(_ message: String) -> Int? {
        let frames = [
            ["frame one", "frame 1", "1コマ", "一コマ", "1番", "프레임 1", "첫 번째"],
            ["frame two", "frame 2", "2コマ", "二コマ", "2番", "프레임 2", "두 번째"],
            ["frame three", "frame 3", "3コマ", "三コマ", "3番", "프레임 3", "세 번째"],
            ["frame four", "frame 4", "4コマ", "四コマ", "4番", "프레임 4", "네 번째"],
        ]
        let matched = frames.indices.filter { index in frames[index].contains(where: message.contains) }
        return matched.count == 1 ? matched[0] : nil
    }

    private static func numericValue(_ message: String, suffix: String) -> Double? {
        guard let separator = message.firstIndex(of: Character(suffix)) else { return nil }
        let prefix = message[..<separator].trimmingCharacters(in: .whitespaces)
        let digits = prefix.reversed().prefix { $0.isNumber }.reversed()
        return Double(String(digits))
    }

    private static func durationValue(_ message: String) -> Double? {
        let pattern = #"(\d+(?:\.\d+)?)\s*(?:seconds?|secs?|秒|초)"#
        guard let expression = try? NSRegularExpression(pattern: pattern),
              let result = expression.firstMatch(in: message, range: NSRange(message.startIndex..., in: message)),
              let range = Range(result.range(at: 1), in: message) else { return nil }
        return Double(message[range])
    }

    private static func removeQuotedContent(_ message: String) -> (String, String?) {
        let pairs: [(Character, Character)] = [("\"", "\""), ("“", "”"), ("「", "」"), ("『", "』")]
        for (open, close) in pairs {
            guard let start = message.firstIndex(of: open) else { continue }
            let content = message.index(after: start)
            guard let end = message[content...].firstIndex(of: close) else { continue }
            return (String(message[..<start]) + " " + String(message[message.index(after: end)...]), String(message[content..<end]))
        }
        return (message, nil)
    }
}

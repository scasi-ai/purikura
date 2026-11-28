import Foundation
import Testing
@testable import PirikuraCore

@Test func previewingEditsKeepsTheSourceAndHandlesThreeLanguages() throws {
    var project = Project()
    let layer = Layer(content: .sticker("★"))
    project.design.layers.append(layer)
    let input = [
        "make it smaller and put it above frame two",
        "小さくして2コマ目の上に移動",
        "작게 만들고 프레임 2 위에 놓아 줘",
    ]
    for request in input {
        guard case let .proposal(operations) = EditingAgent.interpret(request, project: project, selectedLayer: layer.id) else {
            Issue.record("Expected move and scale")
            continue
        }
        #expect(operations.count == 2)
        let preview = try EditingAgent.apply(operations, to: project)
        #expect(preview.design.layers[0].transform.scale < 1)
        #expect(preview.design.layers[0].transform.position.y < project.design.layout.slots[1].y)
        #expect(project.design.layers[0] == layer)
    }
}

@Test func selectedLockedLayerAndPublishingCannotBeChangedByAnAgent() {
    var project = Project()
    let layer = Layer(content: .text("draft"), locked: true)
    project.design.layers.append(layer)
    #expect(EditingAgent.interpret("make it smaller", project: project, selectedLayer: layer.id) == .selectLayer)
    #expect(EditingAgent.interpret("publish the strip", project: project, selectedLayer: layer.id) == .unsupported)
    #expect(EditingAgent.interpret("Add caption “send my draft”", project: project, selectedLayer: layer.id) ==
            .proposal([.putCaption("send my draft")]))
}

@Test func aNamedStickerResolvesOnlyToAnUnambiguousEditableLayer() {
    var project = Project()
    let star = Layer(content: .sticker("★"))
    let heart = Layer(content: .sticker("♥"))
    project.design.layers = [heart, star]
    for request in ["Turn my star into anime and make it smaller", "星をアニメ風にして小さく", "별을 애니메이션풍으로 작게"] {
        guard case let .proposal(edits) = EditingAgent.interpret(request, project: project, selectedLayer: heart.id) else {
            Issue.record("Expected edits to the named star")
            continue
        }
        #expect(edits.count == 2)
        #expect(edits.allSatisfy { $0.layerTarget == star.id })
    }
    project.design.layers.append(Layer(content: .sticker("★")))
    #expect(EditingAgent.interpret("make my star smaller", project: project, selectedLayer: nil) == .selectLayer)
    #expect(EditingAgent.interpret("make my star smaller", project: project, selectedLayer: star.id) ==
            .proposal([.scale(star.id, 1 - 0.18)]))
}

@Test func captionReplacementRequiresTheSelectedCaption() throws {
    var project = Project()
    let caption = Layer(content: .text("Original"))
    let sticker = Layer(content: .sticker("★"))
    project.design.layers = [caption, sticker]
    let requests = ["change caption to “Spring”", "キャプションを「Spring」に変えて", "캡션을 “Spring”으로 바꿔"]
    for request in requests {
        #expect(EditingAgent.interpret(request, project: project, selectedLayer: nil) == .selectLayer)
        #expect(EditingAgent.interpret(request, project: project, selectedLayer: sticker.id) == .selectLayer)
        #expect(EditingAgent.interpret(request, project: project, selectedLayer: caption.id) ==
                .proposal([.editCaption(caption.id, "Spring")]))
    }
    let edited = try EditingAgent.apply([.editCaption(caption.id, "Spring")], to: project)
    #expect(edited.design.layers.map(\.id) == [caption.id, sticker.id])
    #expect(edited.design.layers[0].content == .text("Spring"))
    #expect(project.design.layers[0].content == .text("Original"))
}

@Test func typedTrimAndMuteKeepTheOriginalRecordingAndRespectFrameScope() throws {
    var project = Project()
    let slot = project.slots[0].id
    let take = CapturedShot(image: MediaReference(format: .jpg), sound: MediaReference(format: .m4a))
    try project.setShot(take, for: slot)
    project.mediaPlan = MediaPlan(audibleSlots: [slot])
    let commands = ["Trim frame one to 1.5 seconds and mute", "1コマ目を1.5秒にトリムしてミュート",
                    "프레임 1을 1.5초로 자르고 음소거"]
    for command in commands {
        guard case let .proposal(edits) = EditingAgent.interpret(command, project: project, selectedLayer: nil) else {
            Issue.record("Expected a trim and mute proposal")
            continue
        }
        #expect(edits == [.mute(0), .trim(0, 1.5)])
        let preview = try EditingAgent.apply(edits, to: project)
        #expect(preview.playback(for: slot)?.durationLimit == 1.5)
        #expect(preview.playback(for: slot)?.recording == nil)
        #expect(preview.slots[0].shot == take)
        #expect(project.playback(for: slot)?.recording == take.sound)
        #expect(project.playback(for: slot)?.durationLimit == nil)
    }
    #expect(throws: ProjectError.invalidManifest) { try EditingAgent.apply([.unmute(1)], to: project) }
}

@Test func retakeAndUndoDoNotTransferTrimOrSoundPermissionToReplacementMedia() throws {
    var project = Project()
    let first = project.slots[0].id
    let second = project.slots[1].id
    for slot in [first, second] {
        try project.setShot(CapturedShot(image: MediaReference(format: .jpg), motion: MediaReference(format: .mp4)), for: slot)
    }
    let edited = try EditingAgent.apply([.unmute(0), .trim(0, 1.5), .unmute(1), .trim(1, 2)], to: project)
    var retaken = edited
    let replacement = CapturedShot(image: MediaReference(format: .jpg), motion: MediaReference(format: .mp4))
    try retaken.setShot(replacement, for: first)
    #expect(retaken.playback(for: first)?.includesSound == false)
    #expect(retaken.playback(for: first)?.durationLimit == nil)
    #expect(retaken.playback(for: second) == edited.playback(for: second))
    retaken.restoreMediaPlan(edited.mediaPlan, from: edited.slots)
    #expect(retaken.playback(for: first)?.includesSound == false)
    #expect(retaken.playback(for: first)?.durationLimit == nil)
    #expect(retaken.playback(for: second) == edited.playback(for: second))
    #expect(retaken.slots[0].shot == replacement)

    retaken = try EditingAgent.apply([.unmute(0), .trim(0, 0.8)], to: retaken)
    retaken.restoreMediaPlan(edited.mediaPlan, from: edited.slots)
    #expect(retaken.playback(for: first)?.includesSound == true)
    #expect(retaken.playback(for: first)?.durationLimit == 0.8)
    #expect(retaken.playback(for: second) == edited.playback(for: second))
}

@Test func higherAndLowerMoveTheSelectedLayerInEachLanguage() throws {
    var project = Project()
    let layer = Layer(content: .sticker("★"))
    project.design.layers.append(layer)
    for (request, goesUp) in [("a bit higher", true), ("move it lower", false), ("少し上へ", true), ("조금 내려 줘", false)] {
        guard case let .proposal(operations) = EditingAgent.interpret(request, project: project, selectedLayer: layer.id) else {
            Issue.record("Expected a move for \(request)")
            continue
        }
        let moved = try EditingAgent.apply(operations, to: project).design.layers[0].transform.position.y
        #expect(goesUp ? moved < layer.transform.position.y : moved > layer.transform.position.y, "\(request)")
    }
}

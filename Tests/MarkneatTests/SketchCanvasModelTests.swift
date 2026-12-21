import AppKit
import MarkneatKit
import MarkneatUI
import Testing

@testable import Markneat

/// Without strokes, which `SketchTests` says why.
@MainActor
struct SketchCanvasModelTests {
    @Test
    func aDragOfTheHeightIsOneUndoStepOfTheCanvasOwn() throws {
        let model = SketchCanvasModel(editing: nil, width: 320, appearance: try #require(NSAppearance(named: .aqua)))
        model.beginChange()
        model.change { $0.resize(toHeight: 300) }
        model.change { $0.resize(toHeight: 400) }
        model.endChange()
        #expect(model.sketch.canvasSize.height == 400)
        #expect(model.canUndo)

        model.undo()
        #expect(model.sketch.canvasSize.height == SketchCanvasModel.newHeight)
        #expect(!model.canUndo)
        #expect(model.canRedo)
        model.redo()
        #expect(model.sketch.canvasSize.height == 400)

        model.beginChange()
        model.endChange()
        model.undo()
        #expect(model.sketch.canvasSize.height == SketchCanvasModel.newHeight)
        #expect(model.finished == nil)
    }

    @Test(arguments: [(NSAppearance.Name.aqua, false), (.darkAqua, true)])
    func theFirstInkIsTheAppearancesText(appearance: NSAppearance.Name, inkIsLight: Bool) throws {
        let model = SketchCanvasModel(editing: nil, width: 320, appearance: try #require(NSAppearance(named: appearance)))
        let color = try #require(model.color.usingColorSpace(.sRGB))
        #expect(color.alphaComponent == 1)
        #expect((color.brightnessComponent > 0.5) == inkIsLight)
    }

    @Test
    func eachInkDrawsWithinWhatItCanBe() throws {
        let model = SketchCanvasModel(editing: nil, width: 320, appearance: try #require(NSAppearance(named: .aqua)))
        for thickness in [-1, 0, 0.5, 1, 2] as [CGFloat] {
            model.thickness = thickness
            for tool in SketchCanvasModel.Tool.allCases {
                model.tool = tool
                guard let type = tool.ink else {
                    #expect(model.ink == nil)
                    continue
                }
                let ink = try #require(model.ink)
                #expect(type.validWidthRange.contains(ink.width))
                #expect(ink.ink.inkType == type)
            }
        }
    }
}

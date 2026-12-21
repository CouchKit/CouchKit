import Foundation
import CoreGraphics
import CoreText
import JavaScriptCore

// MARK: - Text Bridge Bindings (Font, Measure, fillText, strokeText)

extension CouchCanvasEngine {
    func installTextBindings(into jsCtx: JSContext) {
        CouchFastFunction.define(jsCtx, "__CK_C_SET_FONT") { [weak self] args in
            guard let id = args.int(0), let family = args.string(1), let size = args.double(2), let weight = args.int(3), let italic = args.bool(4) else { return }
            guard let cv = self?.stateCanvas(for: id) else { return }
            if let rec = cv.recorder { rec.recordFont(family: family, size: size, weight: weight, italic: italic); return }
            cv.state.fontFamily = family
            cv.state.fontSize = size.isFinite && size > 0 ? size : 16.0
            cv.state.fontWeight = max(100, min(900, weight))
            cv.state.fontItalic = italic
        }

        CouchFastFunction.define(jsCtx, "__CK_C_SET_TABULAR_NUMS") { [weak self] args in
            guard let id = args.int(0), let enabled = args.bool(1),
                  let cv = self?.stateCanvas(for: id) else { return }
            if let rec = cv.recorder { rec.recordTabularNums(enabled); return }
            cv.state.tabularNums = enabled
        }

        let loadFontFn: @convention(block) (String) -> Any? = { path in
            return CouchCanvasEngine.registerFont(at: path)
        }
        jsCtx.setObject(loadFontFn, forKeyedSubscript: "__CK_C_LOAD_FONT" as NSString)

        CouchFastFunction.define(jsCtx, "__CK_C_SET_LETTER_SPACING") { [weak self] args in
            guard let id = args.int(0), let px = args.double(1) else { return }
            guard let cv = self?.stateCanvas(for: id), px.isFinite else { return }
            if let rec = cv.recorder { rec.recordLetterSpacing(px); return }
            cv.state.letterSpacing = px
        }

        CouchFastFunction.define(jsCtx, "__CK_C_SET_TEXT_ALIGN") { [weak self] args in
            guard let id = args.int(0), let align = args.int(1),
                  let cv = self?.stateCanvas(for: id) else { return }
            if let rec = cv.recorder { rec.recordTextAlign(align); return }
            cv.state.textAlign = align
        }

        CouchFastFunction.define(jsCtx, "__CK_C_SET_TEXT_BASELINE") { [weak self] args in
            guard let id = args.int(0), let baseline = args.int(1),
                  let cv = self?.stateCanvas(for: id) else { return }
            if let rec = cv.recorder { rec.recordTextBaseline(baseline); return }
            cv.state.textBaseline = baseline
        }

        let measureTextFn: @convention(block) (Int, String) -> Double = { [weak self] id, text in
            guard let cv = self?.stateCanvas(for: id), !text.isEmpty else { return 0.0 }
            let activeState = cv.recorder?.state ?? cv.state
            let line = Self.makeTextLine(text, state: activeState, isStroke: false)
            return CTLineGetTypographicBounds(line, nil, nil, nil)
        }
        jsCtx.setObject(measureTextFn, forKeyedSubscript: "__CK_C_MEASURE_TEXT" as NSString)

        // Full TextMetrics relative to the current textAlign / textBaseline reference point:
        // [width, actualLeft, actualRight, actualAscent, actualDescent, fontAscent, fontDescent].
        let measureTextExFn: @convention(block) (Int, String) -> [Double] = { [weak self] id, text in
            guard let cv = self?.stateCanvas(for: id) else { return [0, 0, 0, 0, 0, 0, 0] }
            let activeState = cv.recorder?.state ?? cv.state
            let line = Self.makeTextLine(text.isEmpty ? " " : text, state: activeState, isStroke: false)
            var ascent: CGFloat = 0, descent: CGFloat = 0, leading: CGFloat = 0
            let typoWidth = CTLineGetTypographicBounds(line, &ascent, &descent, &leading)
            let width = text.isEmpty ? 0 : typoWidth
            let glyphs = text.isEmpty ? .zero : CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
            let alignX = activeState.textAlign == 1 ? width * 0.5 : activeState.textAlign == 2 ? width : 0
            let refY: Double
            switch activeState.textBaseline {
            case 1: refY = Double(ascent)
            case 2: refY = Double(ascent - descent) * 0.5
            case 3: refY = -Double(descent)
            default: refY = 0
            }
            return [
                width,
                alignX - Double(glyphs.minX),
                Double(glyphs.maxX) - alignX,
                Double(glyphs.maxY) - refY,
                refY - Double(glyphs.minY),
                Double(ascent) - refY,
                Double(descent) + refY,
            ]
        }
        jsCtx.setObject(measureTextExFn, forKeyedSubscript: "__CK_C_MEASURE_TEXT_EX" as NSString)

        CouchFastFunction.define(jsCtx, "__CK_C_FILL_TEXT") { [weak self] args in
            guard let self = self, let id = args.int(0), let text = args.string(1), let x = args.double(2), let y = args.double(3), let maxWidth = args.double(4),
                  let cv = self.stateCanvas(for: id) else { return }
            let mw = maxWidth.isNaN ? -1 : maxWidth
            if let rec = cv.recorder { rec.recordFillText(text, x: x, y: y, maxWidth: mw); return }
            self.executeText(cv, text, x, y, mw, isStroke: false, measure: true)
        }

        CouchFastFunction.define(jsCtx, "__CK_C_STROKE_TEXT") { [weak self] args in
            guard let self = self, let id = args.int(0), let text = args.string(1), let x = args.double(2), let y = args.double(3), let maxWidth = args.double(4),
                  let cv = self.stateCanvas(for: id) else { return }
            let mw = maxWidth.isNaN ? -1 : maxWidth
            if let rec = cv.recorder { rec.recordStrokeText(text, x: x, y: y, maxWidth: mw); return }
            self.executeText(cv, text, x, y, mw, isStroke: true, measure: true)
        }
    }
}

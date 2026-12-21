import Foundation
import JavaScriptCore

// MARK: - Lifecycle & Static Draw-List Bridge Bindings

extension CouchCanvasEngine {
    // MARK: Lifecycle (create / resize / destroy)

    func installLifecycleBindings(into jsCtx: JSContext) {
        let createFn: @convention(block) (Int) -> Int = { [weak self] isMain in
            guard let self = self else { return 0 }
            if isMain == 1 {
                let id = self.mainCanvasId
                let gen = self.allocateCanvasGeneration(for: id)
                self.trackingOffscreen(id) {
                    self.setCanvas(self.makeCanvas(id: id, generation: gen), for: id)
                }
                return id
            }
            return self.createOffscreenCanvas()
        }
        jsCtx.setObject(createFn, forKeyedSubscript: "__CK_C_CREATE" as NSString)

        let genFn: @convention(block) () -> Int = { [weak self] in
            self?.resetEpoch ?? 0
        }
        jsCtx.setObject(genFn, forKeyedSubscript: "__CK_C_GEN" as NSString)

        let sizeFn: @convention(block) (Int) -> [Int] = { [weak self] id in
            guard let cv = self?.stateCanvas(for: id) else { return [0, 0] }
            return [cv.width, cv.height]
        }
        jsCtx.setObject(sizeFn, forKeyedSubscript: "__CK_C_SIZE" as NSString)

        CouchFastFunction.define(jsCtx, "__CK_C_RESIZE") { [weak self] args in
            guard let id = args.int(0), let w = args.int(1), let h = args.int(2) else { return }
            guard let self = self else { return }
            guard self.resident == nil || self.retireResident(replacing: id) else { return }
            self.trackingOffscreen(id) {
                if w <= 0 && h <= 0 && id != self.mainCanvasId {
                    if let existing = self.stateCanvas(for: id) {
                        existing.freeBuffer()
                        _ = self.allocateCanvasGeneration(for: id)
                        self.setCanvas(nil, for: id)
                        self.freeIds.append(id)
                    }
                    return
                }
                let canResurrect = id == self.mainCanvasId || (id >= self.minOffscreenId && id < self.nextId)
                if self.stateCanvas(for: id) == nil && w > 0 && h > 0 && canResurrect {
                    guard id == self.mainCanvasId || self.canAllocateOffscreenCanvas() else { return }
                    if let fIdx = self.freeIds.firstIndex(of: id) {
                        self.freeIds.remove(at: fIdx)
                    }
                    let gen = self.allocateCanvasGeneration(for: id)
                    self.setCanvas(self.makeCanvas(id: id, generation: gen), for: id)
                }
                if let cv = self.stateCanvas(for: id) {
                    if w <= 0 || h <= 0 {
                        cv.generation = self.allocateCanvasGeneration(for: id)
                    }
                    cv.resize(w: w, h: h)
                }
            }
        }
    }

    // MARK: Static Draw Lists (beginDrawList / endDrawList / drawList / dispose)

    func installDrawListBindings(into jsCtx: JSContext) {
        let beginFn: @convention(block) (Int) -> Bool = { [weak self] canvasId in
            return self?.beginDrawList(canvasId: canvasId) ?? false
        }
        jsCtx.setObject(beginFn, forKeyedSubscript: "__CK_C_DRAW_LIST_BEGIN" as NSString)

        CouchFastFunction.define(jsCtx, "__CK_C_DRAW_LIST_OVERFLOW") { [weak self] args in
            guard let id = args.int(0) else { return }
            self?.stateCanvas(for: id)?.recorder?.stopForOverflow()
        }

        let saveFn: @convention(block) (Int) -> Bool = { [weak self] canvasId in
            guard let rec = self?.stateCanvas(for: canvasId)?.recorder else { return false }
            rec.recordSave()
            return !rec.overflowed && !rec.invalidated
        }
        jsCtx.setObject(saveFn, forKeyedSubscript: "__CK_C_DRAW_LIST_SAVE" as NSString)

        let canRecordFn: @convention(block) (Int, Double, Double) -> Bool = { [weak self] canvasId, neededCmds, neededWords in
            guard let rec = self?.stateCanvas(for: canvasId)?.recorder,
                  !neededCmds.isNaN, !neededWords.isNaN,
                  neededCmds >= 0, neededWords >= 0 else { return false }
            let cmds = neededCmds > Double(CouchDrawList.maxCommandsPerList)
                ? CouchDrawList.maxCommandsPerList + 1
                : Int(neededCmds.rounded(.up))
            let words = neededWords > Double(CouchDrawList.maxPathWordsPerList)
                ? CouchDrawList.maxPathWordsPerList + 1
                : Int(neededWords.rounded(.up))
            return rec.canRecord(commands: cmds, pathWords: words)
        }
        jsCtx.setObject(canRecordFn, forKeyedSubscript: "__CK_C_DRAW_LIST_CAN_RECORD" as NSString)

        let endFn: @convention(block) (Int) -> [Int] = { [weak self] canvasId in
            guard let list = self?.endDrawList(canvasId: canvasId) else { return [] }
            return [list.id, list.commandCount]
        }
        jsCtx.setObject(endFn, forKeyedSubscript: "__CK_C_DRAW_LIST_END" as NSString)

        let exactSafeInt: (Double, Double) -> Int? = { d, minVal in
            guard d.isFinite, d >= minVal, d <= Double(CouchDrawList.maxListId), d.rounded(.towardZero) == d else { return nil }
            return Int(d)
        }

        CouchFastFunction.define(jsCtx, "__CK_C_DRAW_LIST_PLAY") { [weak self] args in
            guard let self = self,
                  let canvasIdD = args.double(0), let canvasId = exactSafeInt(canvasIdD, 0),
                  let listIdD = args.double(1), let listId = exactSafeInt(listIdD, 1) else { return }
            let dx: Double
            if args.count > 2 {
                guard let parsed = args.double(2) else { return }
                dx = parsed
            } else {
                dx = 0.0
            }
            let dy: Double
            if args.count > 3 {
                guard let parsed = args.double(3) else { return }
                dy = parsed
            } else {
                dy = 0.0
            }
            guard dx.isFinite, dy.isFinite else { return }
            self.measureRaster {
                self.replayDrawList(id: listId, on: canvasId, dx: dx, dy: dy)
            }
        }

        CouchFastFunction.define(jsCtx, "__CK_C_DRAW_LIST_RELEASE") { [weak self] args in
            guard let listIdD = args.double(0), let listId = exactSafeInt(listIdD, 1) else { return }
            self?.releaseDrawList(id: listId)
        }
    }
}

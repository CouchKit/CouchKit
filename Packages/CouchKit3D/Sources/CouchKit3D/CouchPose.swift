import CouchGLShim
import JavaScriptCore

/// Native skeletal pose kernels on the `CouchKit` global: `poseCompose`, `posePalette`,
/// `poseEvalClip`, `poseBlend`, and `poseRenormRot`. Float arrays may be Float32Array or Float64Array.
/// All match their JS loop equivalents bit for bit and throw on wrong array types, out-of-range
/// indices, or overlapping views without writing anything.
public enum CouchPose {
    public static func install(into jsCtx: JSContext) {
        guard let ck = jsCtx.evaluateScript("this.CouchKit || (this.CouchKit = {})"), ck.isObject else { return }
        couch_pose_install(jsCtx.jsGlobalContextRef, JSValueToObject(jsCtx.jsGlobalContextRef, ck.jsValueRef, nil))
    }
}

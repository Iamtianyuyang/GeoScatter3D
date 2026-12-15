package com.geoscatter3d.ui_flutter

/**
 * 零拷贝呈现的时序状态机（**纯 Kotlin**：不引用 Android/Flutter 类型，因此 JVM 单测可跑）。
 *
 * `T` 是平台纹理对象（真机上是 `TextureRegistry.SurfaceProducer`，测试里是个假类）。
 * 把"该不该提交、还能不能重挂"这类判断从 JNI 调用里剥出来，是为了让
 * docs/problem-audit-2026-10-27.md 第 1/2/3 项那三类时序错误**在没有设备的时候也能被测到**；
 * 剩下的（Surface 真的重建没有、native 返回码含义、后台回调时序）必须真机验，见
 * `PresentSurfaceStateMachine` 的 KDoc 末尾。
 *
 * 三条不变式：
 * 1. **「暂时失效」≠「最终释放」**（清单第 1 项）。
 *    旧实现只用一个可空字段 `presentProducer` 同时表达"引用"和"有效性"：
 *    `detachPresentSurface()` 把 `presentProducer` 置空、`presentEngine` 清零，
 *    于是 `onSurfaceCreated` 的守卫 `presentProducer === producer && presentEngine != 0L`
 *    **永假** → 前台恢复后再也不会重挂，画面停在失效纹理/黑屏。
 *    现在失效只把 [surfaceValid] 置假，引用与引擎句柄留着，重挂资格 [canReattach] 仍在。
 * 2. **尺寸只在平台确认成功之后提交**（清单第 3 项）。
 *    旧实现在 `nativeAttachSurface` 返回码检查**之前**就写 `presentWidth/Height`，
 *    失败后同尺寸请求命中"提前成功"分支，永久停在旧尺寸。
 *    现在 [isSameSize] 还要求 [surfaceValid]，失败既不提交尺寸也不留下"已完成"的痕迹。
 * 3. **释放时把所有权交还给调用方**（清单第 2 项）。
 *    [release] 返回被丢弃的 producer，调用方负责 `release()` 平台对象与
 *    `nativeClearSurface(引擎句柄)`——顺序由调用方保证：先清引擎绑定，再丢纹理。
 *
 * 必须真机才能验的残余部分：
 * - `producer.getSurface()` 在恢复后是否真的给出**新的**可用 Surface；
 * - `nativeAttachSurface` 的返回码在非零时引擎内部的交换链处于什么状态；
 * - `resetInBackground` 下 cleanup/created 的实际回调顺序与线程；
 * - 纹理 id 在恢复前后是否保持不变（Dart 侧 `Texture` widget 依赖它）。
 */
class PresentSurfaceStateMachine<T> {
    /** 当前绑定的平台纹理对象；只有 [release] 才会清空它。 */
    var producer: T? = null
        private set

    /** 原生引擎句柄；0 = 没有绑定。失效期间**保留**，否则无权重挂。 */
    var engine: Long = 0L
        private set

    var width: Int = 0
        private set

    var height: Int = 0
        private set

    /** Surface 当前是否可用（切后台 → false；重建并重新附加成功 → true）。 */
    var surfaceValid: Boolean = false
        private set

    val hasProducer: Boolean
        get() = producer != null

    /** 重挂资格：纹理对象还在 **且** 引擎句柄有效（不再依赖"清理时已被置空的字段"）。 */
    val canReattach: Boolean
        get() = hasProducer && engine != 0L

    /** attach 成功后登记。**失败路径不得调用**（不变式 2）。 */
    fun commitAttach(producer: T, engine: Long, width: Int, height: Int) {
        require(engine != 0L) { "commitAttach 需要有效的引擎句柄" }
        require(width > 0 && height > 0) { "commitAttach 需要正数尺寸，实际 ${width}x$height" }
        this.producer = producer
        this.engine = engine
        this.width = width
        this.height = height
        surfaceValid = true
    }

    /**
     * 合成器丢弃 Surface（切后台）。
     *
     * @return true = 调用方需要 `nativeClearSurface(engine)`（引擎不得继续持有失效窗口）；
     *         false = 本来就是失效态，不必重复清理。
     */
    fun onSurfaceLost(): Boolean {
        if (!surfaceValid) return false
        surfaceValid = false
        return true
    }

    /**
     * Surface 重建完成。
     *
     * @return true = 需要重新 attach；资格已随 [release] 消失时返回 false（不假装能恢复）。
     */
    fun onSurfaceRestored(): Boolean = canReattach

    /** 重新 attach 成功：刷新有效性与（可能已变的）尺寸。 */
    fun commitReattach(newWidth: Int = width, newHeight: Int = height): Boolean {
        if (!canReattach) return false
        if (newWidth > 0 && newHeight > 0) {
            width = newWidth
            height = newHeight
        }
        surfaceValid = true
        return true
    }

    /** resize 成功才提交尺寸（不变式 2）。 */
    fun commitResize(newWidth: Int, newHeight: Int) {
        require(newWidth > 0 && newHeight > 0) { "commitResize 需要正数尺寸" }
        width = newWidth
        height = newHeight
    }

    /**
     * 同尺寸请求能否直接回成功？
     *
     * 必须同时满足"尺寸相同"**且**"Surface 当前有效"：失效期间的同尺寸请求是
     * 重挂机会，不是已完成（清单第 3 项）。
     */
    fun isSameSize(requestedWidth: Int, requestedHeight: Int): Boolean =
        surfaceValid && width == requestedWidth && height == requestedHeight

    /**
     * 最终释放（主动 detach / 关闭 / 被新 attach 替换）。
     *
     * @return 被丢弃的纹理对象，交调用方 `release()`；没有绑定时返回 null（幂等）。
     */
    fun release(): T? {
        val discarded = producer
        producer = null
        engine = 0L
        width = 0
        height = 0
        surfaceValid = false
        return discarded
    }
}

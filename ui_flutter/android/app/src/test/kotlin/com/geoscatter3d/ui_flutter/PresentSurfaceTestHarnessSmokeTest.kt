package com.geoscatter3d.ui_flutter

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * 清单 task-2 的可测化点：证明 app 模块的 JVM 单测源集能编译、能被
 * `./gradlew :app:testDebugUnitTest` 跑起来（不依赖设备）。
 *
 * 为什么现在只有冒烟测试：`MainActivity` 里的呈现时序逻辑（attach / cleanup /
 * created / resize / shutdown）目前和 `TextureRegistry.SurfaceProducer`、
 * `MethodChannel.Result`、`nativeAttachSurface` 绑在同一个类里，JVM 侧碰不到。
 * task-7 会把它抽成一个不依赖 Android 类型的纯类
 * `PresentSurfaceStateMachine`，至少暴露这些转移：
 *
 * - `attach(engine, w, h)`：记录 producer/engine/尺寸（**只在成功时**）
 * - `surfaceDestroyed(final: Boolean)`：暂时失效只标 invalid，最终释放才丢 producer
 * - `surfaceCreated()`：只要 engine 仍有效就必须重挂一次且仅一次
 *   （今天 `detachPresentSurface()` 把 `presentProducer` 置空，导致
 *   `onSurfaceCreated` 的守卫 `presentProducer === producer` 永假 —— 清单第 1 项）
 * - `resize(w, h, attach)`：`attach()` 返回失败时**不得**提交新尺寸（清单第 3 项）
 * - `shutdown()`：在途 attach 完成后必须解绑，且引擎句柄排在解绑之后失效（清单第 2 项）
 *
 * 这条冒烟测试同时守住一个工程事实：那个源集一旦被人删掉/依赖被改坏，
 * `testDebugUnitTest` 会直接失败，而不是静默变成"Android 侧没有测试"。
 */
class PresentSurfaceTestHarnessSmokeTest {
    /** 一个最小假 producer，形状对齐 Kotlin 侧真正要抽的接口（便于 task-7 直接复用）。 */
    private class FakeProducer(var attached: Long = 0L, var width: Int = 0, var height: Int = 0) {
        var attachCalls = 0
        var clearCalls = 0
        var released = false

        fun attach(engine: Long, w: Int, h: Int, succeed: Boolean = true): Boolean {
            attachCalls++
            if (!succeed) return false
            attached = engine
            width = w
            height = h
            return true
        }

        fun clear() {
            clearCalls++
            attached = 0L
        }

        fun release() {
            released = true
        }
    }

    @Test
    fun `jvm test source set compiles and runs`() {
        assertEquals(2, 1 + 1)
        assertTrue("源集没被静默清空", FakeProducer().attachCalls == 0)
    }

    @Test
    fun `fake producer distinguishes clear from release - the seam task-7 needs`() {
        val p = FakeProducer()
        assertTrue(p.attach(engine = 7L, w = 1200, h = 900))
        assertEquals(7L, p.attached)

        // 「暂时失效」与「最终释放」必须是两件事：今天 Kotlin 只用一个置空字段表达，
        // 这正是 onSurfaceCreated 再也进不来的原因。
        p.clear()
        assertEquals(0L, p.attached)
        assertNotEquals("clear 不等于 release", true, p.released)

        // 失败注入必须可表达：resize 失败时不能把尺寸当成已提交。
        val q = FakeProducer()
        assertTrue(!q.attach(engine = 9L, w = 800, h = 600, succeed = false))
        assertEquals(0, q.width)
        assertEquals(1, q.attachCalls)
    }
}

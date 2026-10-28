package com.geoscatter3d.ui_flutter

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * [PresentSurfaceStateMachine] 的 JVM 单测：清单第 1/2/3 项在 Kotlin 侧的常驻判据。
 *
 * 每组都写明"旧实现为什么会在这一条上翻车"，这样将来有人把状态机改回
 * 单一可空字段的写法时，红的用例能直接告诉他红的是哪个真实缺陷。
 */
class PresentSurfaceStateMachineTest {
    /** 测试用的假纹理对象：只需要身份，不需要任何 Android 类型。 */
    private class FakeProducer(val id: Int)

    private fun attached(
        state: PresentSurfaceStateMachine<FakeProducer>,
        producer: FakeProducer,
        engine: Long = 7L,
        width: Int = 1200,
        height: Int = 900,
    ) = state.commitAttach(producer, engine, width, height)

    @Test
    fun `切后台再回前台必须还能重挂 - 清单第1项的根因`() {
        val state = PresentSurfaceStateMachine<FakeProducer>()
        val producer = FakeProducer(1)
        attached(state, producer)
        assertTrue(state.surfaceValid)

        // 合成器丢弃 Surface：需要清引擎绑定，但**不能**丢掉重挂资格。
        assertTrue(state.onSurfaceLost())
        assertFalse("失效期间 Surface 不可用", state.surfaceValid)
        assertSame("纹理对象必须留着，否则无权重挂", producer, state.producer)
        assertEquals("引擎句柄必须留着", 7L, state.engine)
        assertTrue("重挂资格仍在", state.canReattach)

        // 前台恢复：旧实现在这里守卫永假（presentProducer 已被自己置空），
        // 于是 reattachCurrentSurface() 永远不会被调用 → 黑屏/停在旧画面。
        assertTrue("created 必须给出重挂机会", state.onSurfaceRestored())
        assertTrue(state.commitReattach())
        assertTrue(state.surfaceValid)
    }

    @Test
    fun `重复的失效通知不得二次清理`() {
        val state = PresentSurfaceStateMachine<FakeProducer>()
        attached(state, FakeProducer(1))
        assertTrue(state.onSurfaceLost())
        assertFalse("已经失效了，不该再要求 nativeClearSurface", state.onSurfaceLost())
    }

    @Test
    fun `最终释放之后不得再有重挂资格 - 区分暂时失效与最终释放`() {
        val state = PresentSurfaceStateMachine<FakeProducer>()
        val producer = FakeProducer(9)
        attached(state, producer)

        assertSame("release 必须把所有权交还调用方去 release()", producer, state.release())
        assertFalse(state.canReattach)
        assertFalse("释放后不该假装能恢复", state.onSurfaceRestored())
        assertFalse("释放后重挂必须失败", state.commitReattach())
        assertNull("release 幂等：第二次没有东西可交", state.release())
        assertEquals(0L, state.engine)
        assertEquals(0, state.width)
    }

    @Test
    fun `resize 失败时不得提交尺寸，同尺寸必须能重试 - 清单第3项`() {
        val state = PresentSurfaceStateMachine<FakeProducer>()
        attached(state, FakeProducer(1), width = 1200, height = 900)

        // 平台请求改成 1350x900：先别提交。
        assertFalse(state.isSameSize(1350, 900))
        // nativeAttachSurface 失败 → 调用方**不**调 commitResize（旧写法在失败前就写了）。
        assertFalse("未提交，尺寸仍是旧值", state.isSameSize(1350, 900))
        assertEquals(1200, state.width)
        assertEquals(900, state.height)

        // 同尺寸再来一次：必须仍然不是"已完成"，也就是必须重试得到机会。
        assertFalse("失败后同尺寸仍要重走一遍，不能提前回成功", state.isSameSize(1350, 900))

        // 这次成功 → 才提交。
        state.commitResize(1350, 900)
        assertTrue(state.isSameSize(1350, 900))
        assertEquals(1350, state.width)
    }

    @Test
    fun `失效期间的同尺寸请求是重挂机会而不是已完成`() {
        val state = PresentSurfaceStateMachine<FakeProducer>()
        attached(state, FakeProducer(1))
        state.onSurfaceLost()
        // 尺寸没变，但 Surface 刚重建 —— 直接回"成功"就等于永远不重新 attach。
        assertFalse(
            "isSameSize 必须同时要求 surfaceValid",
            state.isSameSize(1200, 900),
        )
    }

    /** JUnit 4.12 没有 `assertThrows`（那是 4.13 才加的），而本机离线缓存只有 4.12。 */
    private fun expectIllegal(label: String, block: () -> Unit) {
        try {
            block()
            org.junit.Assert.fail("$label：应当抛 IllegalArgumentException 却没有")
        } catch (expected: IllegalArgumentException) {
            // 期望的拒绝。
        }
    }

    @Test
    fun `非法登记一律拒绝，不许静默收下`() {
        val state = PresentSurfaceStateMachine<FakeProducer>()
        expectIllegal("engine=0") {
            state.commitAttach(FakeProducer(1), engine = 0L, width = 100, height = 100)
        }
        expectIllegal("宽为 0") {
            state.commitAttach(FakeProducer(1), engine = 7L, width = 0, height = 100)
        }
        expectIllegal("高为负") {
            state.commitAttach(FakeProducer(1), engine = 7L, width = 100, height = -3)
        }
        assertFalse("三次都失败了，不该留下任何绑定", state.hasProducer)
    }

    @Test
    fun `被新 attach 替换时旧纹理要交还 - 覆盖 attach 开头的 detachPresentSurface`() {
        val state = PresentSurfaceStateMachine<FakeProducer>()
        val first = FakeProducer(1)
        attached(state, first)
        assertSame(first, state.release())
        val second = FakeProducer(2)
        attached(state, second, engine = 8L, width = 800, height = 600)
        assertSame(second, state.producer)
        assertEquals(8L, state.engine)
        assertTrue(state.surfaceValid)
    }
}

#pragma once

#include <cstddef>
#include <cstdint>

namespace gs3d::runner {

/*
 * 零拷贝外部纹理的**不依赖 Flutter**的核心逻辑。
 *
 * 为什么单独抽出来：这段逻辑里有三个会静默出错的地方，而它们都发生在
 * Flutter 类型之外——
 *   1) 描述符字段（句柄 / 宽高 / 像素格式）填错 ⇒ 黑屏或红蓝对调；
 *   2) 每帧没有 MarkFrame ⇒ 画面永远停在第一帧；
 *   3) 重建时没有先 Unregister ⇒ 纹理泄漏，旧内容残留。
 * 抽出接口后可以用假注册器把它们全部钉住，不需要启动 Flutter（本环境也启动
 * 不了 GUI 进程）。真正的平台适配只剩「把描述符翻译成
 * FlutterDesktopGpuSurfaceDescriptor」，属于纯粹的字段搬运。
 */

/// 像素格式：与 Flutter 的 FlutterDesktopPixelFormat 一一对应。
enum class SurfacePixelFormat : std::int32_t {
    /// 未初始化。生产代码不应使用。
    None = 0,
    Rgba8888 = 1,
    Bgra8888 = 2,
};

/// 交给平台合成的表面描述。
struct SurfaceDescriptor {
    /// 引擎导出的 NT 共享句柄（DXGI shared handle），所有权归引擎。
    void* handle = nullptr;
    std::size_t width = 0;
    std::size_t height = 0;
    SurfacePixelFormat format = SurfacePixelFormat::None;
};

/// 平台纹理注册器的最小接口。生产实现转发到 flutter::TextureRegistrar。
class SurfaceRegistrar {
public:
    virtual ~SurfaceRegistrar() = default;

    /// 注册一块外部纹理，返回纹理 id（负数表示失败）。
    virtual std::int64_t Register(const SurfaceDescriptor& descriptor) = 0;

    /// 通知合成器该纹理有新内容。返回 false 表示 id 不存在。
    virtual bool MarkFrame(std::int64_t texture_id) = 0;

    /// 解绑（异步释放）。
    virtual void Unregister(std::int64_t texture_id) = 0;
};

/*
 * 零拷贝纹理的生命周期与逐帧标记。
 *
 * 用法：Attach 一次（尺寸变化时先 Detach 再 Attach），之后每帧 MarkFrame。
 * 任何一步失败都返回负值 / false，由调用方决定是否退回 RGBA 回读——
 * 这条通路失败**不能**影响可用性。
 */
class ZeroCopyController {
public:
    explicit ZeroCopyController(SurfaceRegistrar* registrar) noexcept
        : registrar_(registrar) {}

    ZeroCopyController(const ZeroCopyController&) = delete;
    ZeroCopyController& operator=(const ZeroCopyController&) = delete;

    /*
     * 建立纹理。返回新的纹理 id；负值表示失败。
     *
     * 会先解绑旧纹理：尺寸/句柄都可能已经变了，复用旧纹理就是拿错误的
     * 分辨率去采样（画面拉伸或越界）。
     */
    std::int64_t Attach(void* shared_handle,
                        std::size_t width,
                        std::size_t height);

    /// 每帧标记。未 Attach 或 id 非法时返回 false。
    bool MarkFrame();

    /// 解绑当前纹理（幂等）。
    void Detach();

    [[nodiscard]] std::int64_t texture_id() const noexcept {
        return texture_id_;
    }

    [[nodiscard]] const SurfaceDescriptor& descriptor() const noexcept {
        return descriptor_;
    }

private:
    SurfaceRegistrar* registrar_ = nullptr;
    SurfaceDescriptor descriptor_{};
    std::int64_t texture_id_ = -1;
};

}  // namespace gs3d::runner

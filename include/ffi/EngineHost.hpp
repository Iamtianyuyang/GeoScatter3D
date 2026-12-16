#pragma once

#include "ffi/FrameChannel.hpp"
#include "ffi/HeadlessRenderKernel.hpp"

#include <atomic>
#include <condition_variable>
#include <cstdint>
#include <deque>
#include <functional>
#include <memory>
#include <mutex>
#include <string>
#include <thread>
#include <vector>

namespace gs3d::ffi {

/*
 * 引擎宿主：把 HeadlessRenderKernel 的全部 Vulkan 调用收敛到唯一渲染线程
 * （docs/spec/vulkan-core.md §4「渲染线程独占 Vk* 对象」）。
 *
 * - invoke()：控制面命令（load/resize/camera/export/...）在渲染线程执行并
 *   等待结果；调用线程按原有同步语义阻塞，但不触碰 Vulkan。
 * - request_frame()：异步渲染请求，渲染中再次请求会被合并（不排队）——
 *   手机端按 120Hz ticker 请求、内核按实际耗时出帧时不会积压。
 * - read_frame_rgba()：只读已发布帧，等待代价上限是一次 memcpy，
 *   不再让 UI 线程等完整的 GPU 提交 + 回读。
 */
class EngineHost {
public:
    using KernelCommand = std::function<int(HeadlessRenderKernel&)>;

    EngineHost() = default;
    ~EngineHost();

    EngineHost(const EngineHost&) = delete;
    EngineHost& operator=(const EngineHost&) = delete;
    EngineHost(EngineHost&&) = delete;
    EngineHost& operator=(EngineHost&&) = delete;

    /// 启动渲染线程并在其上创建内核；0 成功，负值失败（-2 已启动）。
    int start(const HeadlessRenderKernel::Config& config);
    /// 停止渲染线程：先排空已入队命令，再在渲染线程上销毁 Vulkan 资源。
    void stop() noexcept;

    [[nodiscard]] bool running() const noexcept;

    /// 在渲染线程执行命令并等待结果；未运行返回 -2，命令抛异常返回 -3。
    int invoke(const KernelCommand& command);

    /// 请求渲染一帧；渲染中重复请求返回 0 且不重复排队。
    int request_frame();

    /**
     * 同步渲染一帧：在调用线程上等渲染线程画完并发布。
     *
     * 返回 0 = 已发布新帧，1 = 静止跳过（无变化），负值 = 失败。
     *
     * 与 [request_frame] 的分工：异步通路是「本帧 request、下帧才 read」，
     * 每个交互白送一个垂直同步；同步通路把这段延迟收回来，代价是 UI 线程
     * 阻塞一次绘制。**只能用于回读通路**——纹理呈现通路的 present_frame
     * 有 100 ms 的 acquire 超时，同步等它会卡死 UI 线程。
     */
    int render_frame_sync();

    /**
     * 零拷贝通路的每帧入口：一次渲染线程调用里「出帧 + 拷进共享纹理」。
     *
     * 返回 0 = 已写入共享纹理；1 = 静止跳过（画面无变化，不必重传）；
     * 负值 = 失败（调用方退回回读通路）。
     */
    int render_frame_to_external();

    /// 读取最近完成帧（不触发 Vulkan）。0 成功、-1 容量不足、-2 尚无帧。
    int read_frame_rgba(
        std::uint8_t* out,
        std::uint32_t max_bytes,
        std::uint32_t* out_w,
        std::uint32_t* out_h,
        std::uint32_t* out_stride,
        std::uint64_t* out_sequence
    ) const;

    [[nodiscard]] std::uint64_t frame_sequence() const noexcept {
        return channel_.sequence();
    }

    [[nodiscard]] bool frame_ready() const noexcept {
        return channel_.ready();
    }

    /// 最近一帧的渲染耗时（毫秒；仅统计 Vulkan 提交 + 回读）。
    [[nodiscard]] double last_render_ms() const noexcept;
    /**
     * 最近一帧把像素发布到 FrameChannel 的耗时（双缓冲 memcpy）。
     * 它与 kernel 侧的 copy_out_ms 共构成“搬”的成本；均不含 Dart 侧
     * ui.Image 上传与 Flutter 合成。
     */
    [[nodiscard]] double last_publish_ms() const noexcept;
    /**
     * 最近一次把帧拷贝给调用方（UI）的耗时。这跳发生在
     * read_frame_rgba -> FrameChannel::copy 里，是前台每帧实际付出的搬运成本；
     * 与 publish（仅换缓冲，O(1)）不是同一件事。
     */
    [[nodiscard]] double last_to_ui_ms() const noexcept;

    /// 最近一次错误（渲染线程内的失败也会记录到这里）。
    [[nodiscard]] std::string last_error() const;

private:
    void worker_loop();
    bool post(std::function<void()> job);
    /// 出帧的公共实现；返回 0 = 已发布、1 = 静止跳过、负值 = 失败。
    int publish_frame();
    void render_pending_frame();
    void set_error(const std::string& message);

    mutable std::mutex mutex_;
    std::condition_variable cv_;
    std::deque<std::function<void()>> jobs_;
    std::thread worker_;
    bool stopping_ = false;
    bool running_ = false;

    mutable std::mutex error_mutex_;
    std::string last_error_;

    // 仅渲染线程访问
    std::unique_ptr<HeadlessRenderKernel> kernel_;
    std::vector<std::uint8_t> scratch_;

    FrameChannel channel_;
    // 仅渲染线程读写，截图和同步回读不能冒充已发布给前端的帧。
    std::uint64_t published_revision_ = 0;
    std::atomic<bool> frame_in_flight_{false};
    /// 零拷贝通路已发布的帧数（仅诊断用）。
    std::uint64_t external_frame_sequence_ = 0;
    std::atomic<std::int64_t> last_render_us_{0};
    std::atomic<std::int64_t> last_publish_us_{0};
    /// 在 const 的 read_frame_rgba 里更新，所以是 mutable 原子量。
    mutable std::atomic<std::int64_t> last_to_ui_us_{0};
};

}  // namespace gs3d::ffi

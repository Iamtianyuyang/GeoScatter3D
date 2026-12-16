#include "ffi/EngineHost.hpp"

#include <chrono>
#include <exception>
#include <future>
#include <utility>

namespace gs3d::ffi {

EngineHost::~EngineHost() {
    stop();
}

bool EngineHost::running() const noexcept {
    std::lock_guard<std::mutex> lock(mutex_);
    return running_;
}

int EngineHost::start(const HeadlessRenderKernel::Config& config) {
    {
        std::lock_guard<std::mutex> lock(mutex_);
        if (worker_.joinable()) {
            return -2;
        }
        stopping_ = false;
        running_ = false;
        worker_ = std::thread([this] { worker_loop(); });
    }

    auto created = std::make_shared<std::promise<int>>();
    auto future = created->get_future();
    const HeadlessRenderKernel::Config cfg = config;

    const bool queued = post([this, cfg, created]() {
        try {
            auto kernel = std::make_unique<HeadlessRenderKernel>();
            const int rc = kernel->create(cfg);
            if (rc != 0) {
                set_error(kernel->last_error());
                created->set_value(rc);
                return;
            }
            kernel_ = std::move(kernel);
            {
                std::lock_guard<std::mutex> lock(mutex_);
                running_ = true;
            }
            created->set_value(0);
        } catch (const std::exception& ex) {
            set_error(ex.what());
            created->set_value(-3);
        } catch (...) {
            set_error("unknown error while creating render kernel");
            created->set_value(-3);
        }
    });

    if (!queued) {
        created->set_value(-2);
    }

    const int rc = future.get();
    if (rc != 0) {
        stop();
    }
    return rc;
}

void EngineHost::stop() noexcept {
    {
        std::lock_guard<std::mutex> lock(mutex_);
        if (!worker_.joinable()) {
            return;
        }
        stopping_ = true;
    }
    cv_.notify_all();
    worker_.join();

    std::lock_guard<std::mutex> lock(mutex_);
    running_ = false;
    frame_in_flight_.store(false);
}

void EngineHost::worker_loop() {
    // 退出前必须仍在本线程销毁 Vulkan 资源，保证「渲染线程独占」不变量。
    for (;;) {
        std::function<void()> job;
        {
            std::unique_lock<std::mutex> lock(mutex_);
            cv_.wait(lock, [this] { return stopping_ || !jobs_.empty(); });
            if (jobs_.empty()) {
                if (stopping_) {
                    break;
                }
                continue;
            }
            job = std::move(jobs_.front());
            jobs_.pop_front();
        }
        job();
    }

    kernel_.reset();
    published_revision_ = 0;
    scratch_.clear();
}

bool EngineHost::post(std::function<void()> job) {
    {
        std::lock_guard<std::mutex> lock(mutex_);
        if (stopping_ || !worker_.joinable()) {
            return false;
        }
        jobs_.push_back(std::move(job));
    }
    cv_.notify_one();
    return true;
}

int EngineHost::invoke(const KernelCommand& command) {
    if (!running()) {
        return -2;
    }

    auto promise = std::make_shared<std::promise<int>>();
    auto future = promise->get_future();
    const bool queued = post([this, command, promise]() {
        try {
            if (!kernel_) {
                promise->set_value(-2);
                return;
            }
            const int rc = command(*kernel_);
            if (rc < 0 && !kernel_->last_error().empty()) {
                set_error(kernel_->last_error());
            }
            promise->set_value(rc);
        } catch (const std::exception& ex) {
            set_error(ex.what());
            promise->set_value(-3);
        } catch (...) {
            set_error("unknown error in render thread command");
            promise->set_value(-3);
        }
    });

    if (!queued) {
        return -2;
    }
    return future.get();
}

int EngineHost::request_frame() {
    if (!running()) {
        return -2;
    }

    bool expected = false;
    if (!frame_in_flight_.compare_exchange_strong(expected, true)) {
        // 已有一帧在渲染：合并请求，返回成功让调用方继续读旧帧。
        return 0;
    }

    const bool queued = post([this]() {
        render_pending_frame();
        frame_in_flight_.store(false);
    });
    if (!queued) {
        frame_in_flight_.store(false);
        return -2;
    }
    return 0;
}

int EngineHost::publish_frame() {
    if (!kernel_) {
        return -2;
    }
    try {
        // 卸载与异步出帧可能交错，空场景由外壳提供文件入口。
        if (!kernel_->has_dataset()) return -2;
        // 上次由本通路发布的帧才算有效。控制面直接截图、同步取帧都不推进它。
        const auto revision = kernel_->output_revision();
        /*
         * 跳帧判定的第三个条件：相机没有未完成的运动。
         *
         * 惯性推进发生在 render_rgba / present_frame 内部，也就是**跳过的那一帧
         * 里没有**。只看「场景版本没变」就会自锁——输入之后第一帧把版本对齐，
         * 松手检测还没到时间，于是此后再也不出帧，滑行永远开始不了
         * （端到端探针实测 glide_frames=0，纯单测发现不了）。
         */
        if (revision != 0 && published_revision_ == revision &&
            !kernel_->has_pending_motion()) {
            return 1;
        }
        /*
         * 窗口呈现模式：直接画进交换链并 present，不做任何回读。
         * 一帧被跳过（交换链刚重建）不算失败。
         */
        if (kernel_->has_surface()) {
            const auto started = std::chrono::steady_clock::now();
            const int present_rc = kernel_->present_frame();
            last_render_us_.store(
                std::chrono::duration_cast<std::chrono::microseconds>(
                    std::chrono::steady_clock::now() - started
                ).count()
            );
            if (present_rc == -2) {
                return 0;  // 交换链刚重建：本帧没有任何像素发布，但请求已消费
            }
            if (present_rc != 0) {
                set_error(kernel_->last_error());
                return -3;
            } else {
                published_revision_ = kernel_->output_revision();
            }
            return 0;
        }
        const auto viewport = kernel_->viewport_state();
        if (viewport.width == 0 || viewport.height == 0) {
            return 0;
        }
        const std::size_t bytes =
            static_cast<std::size_t>(viewport.width) * viewport.height * 4u;
        if (scratch_.size() < bytes) {
            scratch_.resize(bytes);
        }

        std::uint32_t width = 0;
        std::uint32_t height = 0;
        const auto started = std::chrono::steady_clock::now();
        const int rc = kernel_->render_rgba(
            scratch_.data(),
            static_cast<std::uint32_t>(scratch_.size()),
            &width,
            &height
        );
        const auto finished = std::chrono::steady_clock::now();
        last_render_us_.store(
            std::chrono::duration_cast<std::chrono::microseconds>(
                finished - started
            ).count()
        );

        if (rc != 0) {
            set_error(kernel_->last_error());
            return -3;
        }
        // 发布只交换前后缓冲，保留计时以便识别与读帧线程争用锁的开销。
        const auto publish_started = std::chrono::steady_clock::now();
        channel_.publish(scratch_, width, height, width * 4u);
        published_revision_ = kernel_->output_revision();
        last_publish_us_.store(
            std::chrono::duration_cast<std::chrono::microseconds>(
                std::chrono::steady_clock::now() - publish_started
            ).count()
        );
        return 0;
    } catch (const std::exception& ex) {
        set_error(ex.what());
        return -3;
    } catch (...) {
        set_error("unknown error while rendering frame");
        return -3;
    }
}

void EngineHost::render_pending_frame() { (void)publish_frame(); }

int EngineHost::render_frame_sync() {
    if (!running()) {
        return -2;
    }
    /*
     * 同步出帧：在调用线程上等渲染线程画完并发布，返回 publish_frame 的状态
     * （0 = 已发布新帧，1 = 静止跳过，负值 = 失败）。
     *
     * 为什么需要它：异步通路是「本帧 request、下帧才 read」，等于每个交互
     * 白送一个垂直同步（60 Hz 下 16.7 ms）。而相机输入的响应时间直接决定
     * 「跟手」的感觉，16 ms 已经能被用户看见。同步出帧把这段延迟收回来，
     * 代价是 UI 线程阻塞一次绘制（实测 1.4 ms / 1196×591，约占 60 Hz 预算 8%）。
     *
     * 只在回读通路上使用：纹理呈现通路的 present_frame 有 100 ms 的
     * acquire 超时，同步等它会直接卡死 UI 线程。
     */
    return invoke([this](HeadlessRenderKernel&) { return publish_frame(); });
}

int EngineHost::render_frame_to_external() {
    if (!running()) {
        return -2;
    }
    /*
     * 零拷贝通路的每帧入口：在同一次渲染线程调用里「出帧 + 拷进共享纹理」。
     *
     * 为什么不复用 render_frame_sync + copy 两次调用：两者都落在渲染线程上，
     * 分开就等于每帧多一次跨线程排队与唤醒，而这条通路本身就是为了省搬运。
     *
     * 静止跳过（返回 1）时**不重传**：画面没变，Flutter 那边继续用上一帧的
     * 纹理内容即可。这与回读通路的停表语义一致。
     */
    return invoke([this](HeadlessRenderKernel& kernel) {
        if (!kernel.has_dataset()) return -2;
        const auto revision = kernel.output_revision();
        if (revision != 0 && published_revision_ == revision &&
            !kernel.has_pending_motion()) {
            return 1;  // 画面无变化
        }
        const auto viewport = kernel.viewport_state();
        if (viewport.width == 0 || viewport.height == 0) {
            return -2;
        }
        const std::size_t bytes =
            static_cast<std::size_t>(viewport.width) * viewport.height * 4u;
        if (scratch_.size() < bytes) {
            scratch_.resize(bytes);
        }
        std::uint32_t width = 0;
        std::uint32_t height = 0;
        const auto started = std::chrono::steady_clock::now();
        if (kernel.render_rgba(
                scratch_.data(), static_cast<std::uint32_t>(scratch_.size()),
                &width, &height
            ) != 0) {
            set_error(kernel.last_error());
            return -3;
        }
        last_render_us_.store(
            std::chrono::duration_cast<std::chrono::microseconds>(
                std::chrono::steady_clock::now() - started
            ).count()
        );
        if (kernel.copy_frame_to_external_target() != 0) {
            set_error(kernel.last_error());
            return -3;
        }
        // 共享纹理内容在 copy 时已随 GPU 拷贝更新；标记新帧。
        ++external_frame_sequence_;
        published_revision_ = revision;
        return 0;
    });
}

int EngineHost::read_frame_rgba(
    std::uint8_t* out,
    std::uint32_t max_bytes,
    std::uint32_t* out_w,
    std::uint32_t* out_h,
    std::uint32_t* out_stride,
    std::uint64_t* out_sequence
) const {
    const auto started = std::chrono::steady_clock::now();
    const int rc = channel_.copy(out, max_bytes, out_w, out_h, out_stride, out_sequence);
    last_to_ui_us_.store(
        std::chrono::duration_cast<std::chrono::microseconds>(
            std::chrono::steady_clock::now() - started
        ).count()
    );
    return rc;
}

double EngineHost::last_render_ms() const noexcept {
    return static_cast<double>(last_render_us_.load()) / 1000.0;
}

double EngineHost::last_publish_ms() const noexcept {
    return static_cast<double>(last_publish_us_.load()) / 1000.0;
}

double EngineHost::last_to_ui_ms() const noexcept {
    return static_cast<double>(last_to_ui_us_.load()) / 1000.0;
}

void EngineHost::set_error(const std::string& message) {
    std::lock_guard<std::mutex> lock(error_mutex_);
    last_error_ = message;
}

std::string EngineHost::last_error() const {
    std::lock_guard<std::mutex> lock(error_mutex_);
    return last_error_;
}

}  // namespace gs3d::ffi

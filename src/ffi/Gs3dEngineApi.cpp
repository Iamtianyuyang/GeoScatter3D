#include "ffi/geoscatter3d_ffi.h"

#include "EngineActions.hpp"
#include "command/ActionRegistry.hpp"
#include "control/ComponentRegistry.hpp"
#include "control/ControlPlane.hpp"
#include "ffi/EngineHost.hpp"
#include "ffi/HeadlessRenderKernel.hpp"
#include "util/Log.hpp"
#include "util/PathUtf8.hpp"

#include <atomic>
#include <chrono>
#include <charconv>
#include <utility>
#include <string_view>
#include <cmath>
#include <cstdlib>
#include <filesystem>
#include <fstream>
#include <memory>
#include <mutex>
#include <nlohmann/json.hpp>
#include <string>
#include <thread>

#ifdef _WIN32
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include "platform/NativeFileDialog.hpp"
#else
#include <dlfcn.h>
#include <unistd.h>
#endif

namespace {

std::mutex g_engine_api_mutex;
std::string g_engine_global_error;

const char* retain_cstr(const std::string& value) {
    static thread_local std::string storage;
    storage = value;
    return storage.c_str();
}

std::filesystem::path module_dir();

std::string resolve_default_shader_dir() {
    const auto shaders = module_dir() / "assets" / "shaders";
    if (std::filesystem::exists(shaders / "point.vert.spv") &&
        std::filesystem::exists(shaders / "point.frag.spv")) {
        return gs3d::util::path_to_utf8(shaders);
    }
    const char* env = std::getenv("GS3D_SHADER_DIR");
    if (env != nullptr && env[0] != '\0') return env;
    return "assets/shaders";
}

}  // namespace

/*
 * 引擎句柄：唯一渲染线程由 EngineHost 持有，所有 Vulkan 调用都在该线程执行。
 * 公开 API 不向调用方暴露任何 Vulkan 类型或平台窗口句柄。
 */
struct gs3d_engine {
    gs3d::ffi::EngineHost host;
    /// 单一语义命令层：FFI / TCP 控制面 / MCP / CLI 共用同一份动作表。
    gs3d::command::ActionRegistry actions;

    /*
     * 可选控制面（S3）：GS3D_CONTROL_PORT 非空时启动。
     * poll 义务由专用 drain 线程承担：它不碰 Vulkan，只把请求交给分发器；
     * 动作再经 host.invoke 投递到渲染线程执行（与 ThreadAffinity 一致，
     * 也不会在渲染线程上自旋等待自己）。
     */
    std::unique_ptr<gs3d::control::ComponentRegistry> control_registry;
    std::unique_ptr<gs3d::control::ControlPlane> control;
    std::thread control_drain;
    std::atomic<bool> control_stop{false};
    std::atomic<bool> control_quit{false};
    std::optional<gs3d::control::CapturedImage> pending_capture;
    std::filesystem::path control_endpoint_path;
    std::string control_endpoint_json;
};

namespace {

std::int64_t current_pid() {
#ifdef _WIN32
    return static_cast<std::int64_t>(GetCurrentProcessId());
#else
    return static_cast<std::int64_t>(getpid());
#endif
}

/// 控制面端口解析：GS3D_CONTROL_PORT 未设/为空 → 不启动；0 或 auto → 系统分配。
bool resolve_control_port(std::uint16_t& port) {
    const char* raw = std::getenv("GS3D_CONTROL_PORT");
    if (raw == nullptr || raw[0] == '\0') return false;
    if (std::string(raw) == "auto") {
        port = 0;
        return true;
    }
    const std::string_view input(raw);
    const auto end = raw + input.size();
    const auto parsed = std::from_chars(raw, end, port);
    if (parsed.ec != std::errc{} || parsed.ptr != end) return false;
    return true;
}

/*
 * 本模块（gs3d_ffi.dll / libgs3d_ffi.so）所在目录；失败时返回空串。
 */
std::filesystem::path module_dir() {
#ifdef _WIN32
    wchar_t buffer[32768] = {};
    HMODULE module = nullptr;
    const BOOL ok = GetModuleHandleExW(
        GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS |
            GET_MODULE_HANDLE_EX_FLAG_UNCHANGED_REFCOUNT,
        reinterpret_cast<LPCWSTR>(&module_dir),
        &module
    );
    if (ok != 0) {
        const DWORD length = GetModuleFileNameW(module, buffer, 32768);
        if (length > 0 && length < 32768) {
            return std::filesystem::path(buffer).parent_path();
        }
    }
    return {};
#else
    Dl_info info{};
    if (dladdr(reinterpret_cast<const void*>(&module_dir), &info) != 0 &&
        info.dli_fname != nullptr) {
        return std::filesystem::path(info.dli_fname).parent_path();
    }
    return {};
#endif
}

/*
 * 端点发现文件路径。
 *
 * 必须以模块目录为锚点，不能用 CWD 相对路径：桌面 App 经常由资源管理器或
 * 脚本从别的目录启动，CWD 每次都变，端点文件就会落到不同地方，而 gs3d_mcp
 * 按自己的位置去找——发现链直接断掉（实测：Runner 以 C:\Windows 为 CWD 启动时，
 * 文件被写成相对 tmp\，写入失败而控制面仍在监听，构成“半可用”状态）。
 * GS3D_CONTROL_ENDPOINT 仍可覆盖（测试与多实例）。
 */
std::filesystem::path control_endpoint_path() {
    const char* raw = std::getenv("GS3D_CONTROL_ENDPOINT");
    if (raw != nullptr && raw[0] != '\0') return gs3d::util::path_from_utf8(raw);
    return module_dir() / "tmp" / "gs3d-control.json";
}

/*
 * 启动控制面并写出端点文件。
 * 任何一步失败都只降级单向日志：控制面不可用时引擎仍以纯 FFI 方式可用
 * （与 materialControlPlane 的既有约定一致）。
 */
bool start_control_plane(
    gs3d_engine& engine, std::uint16_t port, std::string endpoint_path) {
    if (engine.control) return true;  // 幂等

    engine.control_quit.store(false);
    engine.control_registry =
        std::make_unique<gs3d::control::ComponentRegistry>();
    engine.control = std::make_unique<gs3d::control::ControlPlane>(
        *engine.control_registry,
        gs3d::control::CaptureCallbacks{
            [&engine] {
                engine.pending_capture = gs3d::ffi::capture_viewport(engine.host, true);
                return engine.pending_capture.has_value();
            },
            [&engine] { return std::exchange(engine.pending_capture, std::nullopt); }
        },
        &engine.actions
    );
    std::string error;
    if (!engine.control->start(port, error)) {
        gs3d::util::log::warning()
            << "[Gs3dEngine] 控制面启动失败，继续以纯 FFI 运行: " << error
            << '\n';
        engine.control.reset();
        engine.control_registry.reset();
        return false;
    }

    engine.control_stop.store(false);
    engine.control_drain = std::thread([&engine] {
        while (!engine.control_stop.load()) {
            engine.control->poll(&engine.control_quit);
            std::this_thread::sleep_for(std::chrono::milliseconds(10));
        }
    });

    engine.control_endpoint_path = endpoint_path.empty()
        ? control_endpoint_path() : gs3d::util::path_from_utf8(endpoint_path);
    engine.control_endpoint_json = nlohmann::json{
        {"pid", current_pid()},
        {"port", engine.control->bound_port()},
        {"transport", "tcp-jsonrpc"},
    }
                                            .dump();
    std::error_code ec;
    const auto parent = std::filesystem::path(
                            engine.control_endpoint_path)
                            .parent_path();
    if (!parent.empty()) {
        std::filesystem::create_directories(parent, ec);
    }
    std::ofstream out(engine.control_endpoint_path);
    if (out) {
        out << engine.control_endpoint_json;
    }
    /*
     * 成功与失败都要留一行日志：端点写不出去时，控制面其实在监听，
     * 但没人能发现它——只有一行日志才能把这种"半可用"状态暴露出来。
     */
    if (out) {
        gs3d::util::log::info()
            << "[Gs3dEngine] 控制面已监听 127.0.0.1:"
            << engine.control->bound_port()
            << "，端点文件: " << gs3d::util::path_to_utf8(engine.control_endpoint_path) << std::endl;
    } else {
        gs3d::util::log::warning()
            << "[Gs3dEngine] 控制面已监听 127.0.0.1:"
            << engine.control->bound_port()
            << "，但端点文件写入失败: " << gs3d::util::path_to_utf8(engine.control_endpoint_path) << std::endl;
    }
    return true;
}

/// 环境变量驱动的自动启动（ViewerApp / CLI 用）。
void start_control_plane_from_env(gs3d_engine& engine) {
    std::uint16_t port = 0;
    if (!resolve_control_port(port)) return;
    (void)start_control_plane(engine, port, std::string{});
}

void stop_control_plane(gs3d_engine& engine) {
    engine.control_stop.store(true);
    if (engine.control_drain.joinable()) {
        engine.control_drain.join();
    }
    if (engine.control) {
        engine.control->stop();
        engine.control.reset();
    }
    engine.control_registry.reset();
    if (!engine.control_endpoint_path.empty()) {
        std::error_code ec;
        // 仅清理本实例登记的端点；另一实例有可能后来覆盖了发现文件。
        std::ifstream input(engine.control_endpoint_path);
        std::string current;
        if (std::getline(input, current) && current == engine.control_endpoint_json) {
            input.close();
            std::filesystem::remove(engine.control_endpoint_path, ec);
        }
    }
    // 清空发现信息：stop 后 controlEndpoint() 必须如实报 enabled=false，
    // 否则调用方会把已关闭的端口当成可用端点。
    engine.pending_capture.reset();
    engine.control_endpoint_json.clear();
    engine.control_endpoint_path.clear();
}

}  // namespace

extern "C" {

const char* gs3d_engine_last_global_error(void) {
    std::lock_guard<std::mutex> lock(g_engine_api_mutex);
    return retain_cstr(g_engine_global_error);
}

gs3d_engine* gs3d_engine_create(const gs3d_engine_config* cfg) {
    std::lock_guard<std::mutex> lock(g_engine_api_mutex);
    g_engine_global_error.clear();
    try {
        gs3d::ffi::HeadlessRenderKernel::Config kcfg;
        if (cfg != nullptr) {
            if (cfg->viewport_width > 0 && cfg->viewport_height > 0) {
                kcfg.width = cfg->viewport_width;
                kcfg.height = cfg->viewport_height;
            }
            if (cfg->preferred_gpu_uuid != nullptr &&
                cfg->preferred_gpu_uuid[0] != '\0') {
                kcfg.preferred_gpu = cfg->preferred_gpu_uuid;
            }
            if (cfg->shader_dir != nullptr && cfg->shader_dir[0] != '\0') {
                kcfg.shader_dir = cfg->shader_dir;
            }
            kcfg.enable_validation = cfg->enable_validation != 0;
        }
        // 未显式指定时回退到与 DLL 同目录解析出的资产路径。否则
        // PointPipeline 会退回相对路径 assets/shaders，一旦工作目录不是
        // 仓库根就会静默取不到着色器。
        if (kcfg.shader_dir.empty()) {
            kcfg.shader_dir = resolve_default_shader_dir();
        }
        auto engine = std::make_unique<gs3d_engine>();
        const int rc = engine->host.start(kcfg);
        if (rc != 0) {
            g_engine_global_error = engine->host.last_error();
            return nullptr;
        }
        if (!gs3d::ffi::register_engine_actions(
                engine->actions, engine->host
            )) {
            g_engine_global_error = "failed to register engine actions";
            return nullptr;
        }
        start_control_plane_from_env(*engine);
        return engine.release();
    } catch (const std::exception& ex) {
        g_engine_global_error = ex.what();
        return nullptr;
    } catch (...) {
        g_engine_global_error = "unknown error in gs3d_engine_create";
        return nullptr;
    }
}

gs3d_engine* gs3d_engine_create_simple(uint32_t width, uint32_t height) {
    gs3d_engine_config cfg{};
    cfg.viewport_width = width;
    cfg.viewport_height = height;
    cfg.preferred_gpu_uuid = nullptr;
    static const std::string shader_dir = resolve_default_shader_dir();
    cfg.shader_dir = shader_dir.c_str();
    cfg.enable_validation = 0;
    return gs3d_engine_create(&cfg);
}

void gs3d_engine_destroy(gs3d_engine* e) {
    if (e == nullptr) return;
    stop_control_plane(*e);
    delete e;
}

const char* gs3d_engine_control_endpoint(gs3d_engine* e) {
    if (e == nullptr) {
        return retain_cstr(
            nlohmann::json{{"enabled", false}, {"error", "null engine"}}.dump()
        );
    }
    if (e->control_endpoint_json.empty()) {
        return retain_cstr(nlohmann::json{{"enabled", false}}.dump());
    }
    return retain_cstr(
        nlohmann::json{{"enabled", true},
                       {"endpoint", nlohmann::json::parse(
                                        e->control_endpoint_json)}}
            .dump()
    );
}

const char* gs3d_engine_control_start(
    gs3d_engine* e, uint16_t port, const char* endpoint_path) {
    if (e == nullptr) {
        return retain_cstr(
            nlohmann::json{{"enabled", false}, {"error", "null engine"}}.dump()
        );
    }
    const std::string path =
        endpoint_path == nullptr ? std::string{} : std::string(endpoint_path);
    if (!start_control_plane(*e, port, path)) {
        return retain_cstr(
            nlohmann::json{{"enabled", false},
                           {"error", "control plane start failed"}}
                .dump()
        );
    }
    return gs3d_engine_control_endpoint(e);
}

int32_t gs3d_engine_control_quit_requested(gs3d_engine* e) {
    return e != nullptr && e->control_quit.load() ? 1 : 0;
}

void gs3d_engine_control_stop(gs3d_engine* e) {
    if (e == nullptr) return;
    stop_control_plane(*e);
}

int32_t gs3d_engine_load_dataset(gs3d_engine* e, const char* path) {
    if (e == nullptr || path == nullptr) return -1;
    const std::string dataset_path = path;
    return e->host.invoke([&dataset_path](gs3d::ffi::HeadlessRenderKernel& k) {
        return k.load_dataset(dataset_path);
    });
}

int32_t gs3d_engine_load_sample(gs3d_engine* e) {
    if (e == nullptr) return -1;
    return e->host.invoke([](gs3d::ffi::HeadlessRenderKernel& k) {
        return k.load_sample();
    });
}

int32_t gs3d_engine_load_synthetic(gs3d_engine* e, uint64_t point_count) {
    if (e == nullptr) return -1;
    return e->host.invoke([point_count](gs3d::ffi::HeadlessRenderKernel& k) {
        return k.load_synthetic(point_count);
    });
}

int32_t gs3d_engine_set_surface(
    gs3d_engine* e, const gs3d_surface_provider* provider,
    uint32_t width, uint32_t height) {
    if (e == nullptr || provider == nullptr) return -1;
    gs3d::render::VulkanSurfaceProvider surface_provider{};
    surface_provider.instance_extensions = provider->instance_extensions;
    surface_provider.instance_extension_count = provider->instance_extension_count;
    surface_provider.create_surface = provider->create_surface;
    surface_provider.user_data = provider->user_data;
    const auto captured = surface_provider;
    return e->host.invoke(
        [captured, width, height](gs3d::ffi::HeadlessRenderKernel& k) {
            return k.attach_surface(captured, width, height);
        }
    );
}

int32_t gs3d_engine_clear_surface(gs3d_engine* e) {
    if (e == nullptr) return -1;
    return e->host.invoke([](gs3d::ffi::HeadlessRenderKernel& k) {
        k.detach_surface();
        return 0;
    });
}

int32_t gs3d_engine_present_frame(gs3d_engine* e) {
    if (e == nullptr) return -1;
    return e->host.invoke([](gs3d::ffi::HeadlessRenderKernel& k) {
        return k.present_frame();
    });
}

int32_t gs3d_engine_render_frame_sync(gs3d_engine* e) {
    if (e == nullptr) return -1;
    return e->host.render_frame_sync();
}

const char* gs3d_engine_present_capabilities(gs3d_engine* e) {
    if (e == nullptr) return R"({"ok":false,"error":"null engine"})";
    /*
     * 返回的文本由本线程的静态缓冲持有：有效期到下一次同类调用
     * （与 actions_list 的约定一致，调用方不得释放）。
     */
    static thread_local std::string buffer;
    std::string& out = buffer;
    out.clear();
    const int rc = e->host.invoke([&out](gs3d::ffi::HeadlessRenderKernel& k) {
        out = k.present_capabilities_json();
        return 0;
    });
    if (rc != 0 || out.empty()) {
        return R"({"ok":false,"error":"engine unavailable"})";
    }
    return out.c_str();
}

int32_t gs3d_engine_external_present_enable(gs3d_engine* e) {
    if (e == nullptr) return -1;
    return e->host.invoke(
        [](gs3d::ffi::HeadlessRenderKernel& k) {
            return k.ensure_external_present_target();
        }
    );
}

int32_t gs3d_engine_external_present_copy(gs3d_engine* e) {
    if (e == nullptr) return -1;
    return e->host.invoke(
        [](gs3d::ffi::HeadlessRenderKernel& k) { return k.copy_frame_to_external_target(); }
    );
}

int32_t gs3d_engine_render_frame_external(gs3d_engine* e) {
    if (e == nullptr) return -1;
    return e->host.render_frame_to_external();
}

const char* gs3d_engine_external_present_info(gs3d_engine* e) {
    if (e == nullptr) return R"({"ok":false,"error":"null engine"})";
    static thread_local std::string buffer;
    std::string& out = buffer;
    out.clear();
    const int rc = e->host.invoke([&out](gs3d::ffi::HeadlessRenderKernel& k) {
        out = k.external_present_info_json();
        return 0;
    });
    if (rc != 0 || out.empty()) {
        return R"({"ok":false,"error":"engine unavailable"})";
    }
    return out.c_str();
}

int32_t gs3d_engine_external_present_read_back(
    gs3d_engine* e, uint8_t* out_rgba, uint32_t max_bytes
) {
    if (e == nullptr) return -1;
    return e->host.invoke(
        [out_rgba, max_bytes](gs3d::ffi::HeadlessRenderKernel& k) {
            return k.read_back_external_target(out_rgba, max_bytes);
        }
    );
}

int32_t gs3d_engine_has_surface(gs3d_engine* e) {
    if (e == nullptr) return 0;
    return e->host.invoke([](gs3d::ffi::HeadlessRenderKernel& k) {
        return k.has_surface() ? 1 : 0;
    });
}

int32_t gs3d_engine_set_point_budget(gs3d_engine* e, uint64_t max_points) {
    if (e == nullptr) return -1;
    return e->host.invoke([max_points](gs3d::ffi::HeadlessRenderKernel& k) {
        k.set_point_budget(max_points);
        return 0;
    });
}

uint64_t gs3d_engine_source_point_count(gs3d_engine* e) {
    if (e == nullptr) return 0;
    auto count = std::make_shared<std::uint64_t>(0);
    const int rc = e->host.invoke([count](gs3d::ffi::HeadlessRenderKernel& k) {
        *count = k.lod_state().source_points;
        return 0;
    });
    return rc == 0 ? *count : 0;
}

uint64_t gs3d_engine_drawn_point_count(gs3d_engine* e) {
    if (e == nullptr) return 0;
    auto count = std::make_shared<std::uint64_t>(0);
    const int rc = e->host.invoke([count](gs3d::ffi::HeadlessRenderKernel& k) {
        *count = k.lod_state().drawn_points;
        return 0;
    });
    return rc == 0 ? *count : 0;
}

int32_t gs3d_engine_unload_dataset(gs3d_engine* e) {
    if (e == nullptr) return -1;
    return e->host.invoke([](gs3d::ffi::HeadlessRenderKernel& k) {
        k.unload_dataset();
        return 0;
    });
}

int32_t gs3d_engine_resize(gs3d_engine* e, uint32_t w, uint32_t h) {
    if (e == nullptr) return -1;
    return e->host.invoke([w, h](gs3d::ffi::HeadlessRenderKernel& k) {
        return k.resize(w, h);
    });
}

int32_t gs3d_engine_set_point_size(gs3d_engine* e, float size) {
    if (e == nullptr) return -1;
    return e->host.invoke([size](gs3d::ffi::HeadlessRenderKernel& k) {
        k.set_point_size(size);
        return 0;
    });
}

int32_t gs3d_engine_set_view_scale(gs3d_engine* e, float scale) {
    if (e == nullptr) return -1;
    return e->host.invoke([scale](gs3d::ffi::HeadlessRenderKernel& k) {
        return k.set_view_scale(scale);
    });
}

int32_t gs3d_engine_set_colormap_index(gs3d_engine* e, int32_t index) {
    if (e == nullptr) return -1;
    return e->host.invoke([index](gs3d::ffi::HeadlessRenderKernel& k) {
        k.set_colormap_index(index);
        return 0;
    });
}

int32_t gs3d_engine_set_point_shape(gs3d_engine* e, int32_t shape) {
    if (e == nullptr) return -1;
    return e->host.invoke([shape](gs3d::ffi::HeadlessRenderKernel& k) {
        k.set_point_shape(shape);
        return 0;
    });
}

int32_t gs3d_engine_set_value_clip(
    gs3d_engine* e, int32_t enabled, float min_v, float max_v) {
    if (e == nullptr) return -1;
    return e->host.invoke(
        [enabled, min_v, max_v](gs3d::ffi::HeadlessRenderKernel& k) {
            k.set_value_clip(enabled != 0, min_v, max_v);
            return 0;
        }
    );
}

int32_t gs3d_engine_set_height_source(gs3d_engine* e, int32_t source) {
    if (e == nullptr) return -1;
    return e->host.invoke([source](gs3d::ffi::HeadlessRenderKernel& k) {
        k.set_height_source(source);
        return 0;
    });
}

int32_t gs3d_engine_set_color_source(gs3d_engine* e, int32_t source) {
    if (e == nullptr) return -1;
    return e->host.invoke([source](gs3d::ffi::HeadlessRenderKernel& k) {
        k.set_color_source(source);
        return 0;
    });
}

int32_t gs3d_engine_set_height_exaggeration(gs3d_engine* e, float mult) {
    if (e == nullptr) return -1;
    return e->host.invoke([mult](gs3d::ffi::HeadlessRenderKernel& k) {
        k.set_height_exaggeration(mult);
        return 0;
    });
}

int32_t gs3d_engine_set_background(
    gs3d_engine* e, float r, float g, float b, float a) {
    if (e == nullptr) return -1;
    return e->host.invoke([r, g, b, a](gs3d::ffi::HeadlessRenderKernel& k) {
        k.set_background(r, g, b, a);
        return 0;
    });
}

int32_t gs3d_engine_export(
    gs3d_engine* e, const char* path, const char* format) {
    if (e == nullptr || path == nullptr) return -1;
    const std::string out_path = path;
    const std::string out_format = format != nullptr ? format : "ply";
    return e->host.invoke(
        [&out_path, &out_format](gs3d::ffi::HeadlessRenderKernel& k) {
            return k.export_dataset(out_path, out_format);
        }
    );
}

int32_t gs3d_engine_pick_point(
    gs3d_engine* e, float screen_x, float screen_y,
    float tolerance_px, float* out_point_xyzv) {
    if (e == nullptr) return -1;
    return e->host.invoke(
        [screen_x, screen_y, tolerance_px, out_point_xyzv](
            gs3d::ffi::HeadlessRenderKernel& k
        ) {
            return k.pick_point(screen_x, screen_y, tolerance_px, out_point_xyzv);
        }
    );
}

int32_t gs3d_engine_gizmo_axis(gs3d_engine* e, int32_t axis) {
    if (e == nullptr) return -1;
    return e->host.invoke([axis](gs3d::ffi::HeadlessRenderKernel& k) {
        return k.gizmo_axis(axis);
    });
}

int32_t gs3d_engine_clear_tile_cache(gs3d_engine* e) {
    if (e == nullptr) return -1;
    return e->host.invoke([](gs3d::ffi::HeadlessRenderKernel& k) {
        return k.clear_tile_cache();
    });
}

int32_t gs3d_engine_read_frame_png(
    gs3d_engine* e, uint8_t* out, uint32_t max_bytes, uint32_t* out_len) {
    if (e == nullptr || out == nullptr || out_len == nullptr) return -1;
    return e->host.invoke([out, max_bytes, out_len](
                              gs3d::ffi::HeadlessRenderKernel& k
                          ) {
        return k.encode_last_frame_png(out, max_bytes, out_len);
    });
}

int32_t gs3d_engine_set_camera_look_at(
    gs3d_engine* e,
    float pos_x, float pos_y, float pos_z,
    float tgt_x, float tgt_y, float tgt_z,
    float up_x, float up_y, float up_z) {
    if (e == nullptr) return -1;
    return e->host.invoke(
        [=](gs3d::ffi::HeadlessRenderKernel& k) {
            k.set_camera_look_at(
                pos_x, pos_y, pos_z, tgt_x, tgt_y, tgt_z, up_x, up_y, up_z
            );
            return 0;
        }
    );
}

int32_t gs3d_engine_reset_camera(gs3d_engine* e) {
    if (e == nullptr) return -1;
    return e->host.invoke([](gs3d::ffi::HeadlessRenderKernel& k) {
        k.reset_camera_to_bounds();
        return 0;
    });
}

int32_t gs3d_engine_camera_input(
    gs3d_engine* e,
    float rotate_dx, float rotate_dy,
    float pan_dx, float pan_dy, float scroll_y) {
    if (e == nullptr) return -1;
    return e->host.invoke(
        [=](gs3d::ffi::HeadlessRenderKernel& k) {
            return k.camera_input(rotate_dx, rotate_dy, pan_dx, pan_dy, scroll_y);
        }
    );
}

const char* gs3d_engine_actions_list(gs3d_engine* e) {
    if (e == nullptr) {
        return retain_cstr(
            nlohmann::json{{"ok", false},
                           {"code", "internal"},
                           {"error", "null engine"}}
                .dump()
        );
    }
    return retain_cstr(
        nlohmann::json{{"ok", true}, {"actions", e->actions.list()}}.dump()
    );
}

const char* gs3d_engine_action_describe(gs3d_engine* e, const char* name) {
    if (e == nullptr || name == nullptr) {
        return retain_cstr(
            nlohmann::json{{"ok", false},
                           {"code", "internal"},
                           {"error", "null engine or name"}}
                .dump()
        );
    }
    nlohmann::json spec = e->actions.describe(name);
    if (spec.is_null()) {
        return retain_cstr(
            nlohmann::json{{"ok", false},
                           {"code", "unknown_action"},
                           {"error", std::string("unknown action: ") + name}}
                .dump()
        );
    }
    return retain_cstr(nlohmann::json{{"ok", true}, {"action", spec}}.dump());
}

const char* gs3d_engine_action_execute(
    gs3d_engine* e, const char* name, const char* params_json) {
    if (e == nullptr || name == nullptr) {
        return retain_cstr(
            nlohmann::json{{"ok", false},
                           {"code", "internal"},
                           {"error", "null engine or name"}}
                .dump()
        );
    }
    nlohmann::json params = nlohmann::json::object();
    if (params_json != nullptr && params_json[0] != '\0') {
        try {
            params = nlohmann::json::parse(params_json);
        } catch (const std::exception& ex) {
            return retain_cstr(
                nlohmann::json{{"ok", false},
                               {"code", "invalid_params"},
                               {"error", std::string("invalid params: ") +
                                             ex.what()}}
                    .dump()
            );
        }
        if (!params.is_object()) {
            return retain_cstr(
                nlohmann::json{{"ok", false},
                               {"code", "invalid_params"},
                               {"error", "params must be a JSON object"}}
                    .dump()
            );
        }
    }
    try {
        return retain_cstr(gs3d::command::to_json(e->actions.invoke(name, params))
                               .dump(-1, ' ', false, nlohmann::json::error_handler_t::replace));
    } catch (...) {
        return R"({"ok":false,"code":"internal","error":"引擎命令执行失败"})";
    }
}

int32_t gs3d_engine_render_rgba(
    gs3d_engine* e, uint8_t* out_rgba, uint32_t max_bytes,
    uint32_t* out_w, uint32_t* out_h) {
    if (e == nullptr) return -1;
    return e->host.invoke([out_rgba, max_bytes, out_w, out_h](
                              gs3d::ffi::HeadlessRenderKernel& k
                          ) {
        return k.render_rgba(out_rgba, max_bytes, out_w, out_h);
    });
}

int32_t gs3d_engine_request_frame(gs3d_engine* e) {
    if (e == nullptr) return -1;
    return e->host.request_frame();
}

int32_t gs3d_engine_read_frame_rgba(
    gs3d_engine* e, uint8_t* out_rgba, uint32_t max_bytes,
    uint32_t* out_w, uint32_t* out_h,
    uint32_t* out_stride, uint64_t* out_sequence) {
    if (e == nullptr) return -1;
    // 注意：out_rgba 可为 NULL（max_bytes=0），此时只回填实际宽高并返回 -1，
    // 让调用方据此扩容 —— 首次读取时调用方还不知道帧尺寸。
    return e->host.read_frame_rgba(
        out_rgba, max_bytes, out_w, out_h, out_stride, out_sequence
    );
}

uint64_t gs3d_engine_frame_sequence(gs3d_engine* e) {
    if (e == nullptr) return 0;
    return e->host.frame_sequence();
}

double gs3d_engine_last_render_ms(gs3d_engine* e) {
    if (e == nullptr) return 0.0;
    return e->host.last_render_ms();
}

const char* gs3d_engine_get_snapshot_json(gs3d_engine* e) {
    if (e == nullptr) return retain_cstr("{}");
    // 结果通过 shared_ptr 在渲染线程写入；invoke 的 future 已建立先行发生关系。
    auto payload = std::make_shared<std::string>();
    e->host.invoke([payload](gs3d::ffi::HeadlessRenderKernel& k) {
        const auto cam = k.camera_state();
        const auto ren = k.render_state();
        const auto vp = k.viewport_state();
        const auto lod = k.lod_state();
        nlohmann::json snap;
        snap["id"] = "engine.snapshot";
        snap["ready"] = k.has_dataset();
        snap["point_count"] = lod.source_points;
        snap["drawn_point_count"] = lod.drawn_points;
        snap["lod_level"] = lod.level_index;
        snap["lod_level_count"] = lod.level_count;
        snap["camera"] = {
            {"azimuth", cam.azimuth_deg},
            {"elevation", cam.elevation_deg},
            {"zoom", cam.zoom},
            {"pan", {cam.pan[0], cam.pan[1]}},
            {"position", {cam.position[0], cam.position[1], cam.position[2]}},
            {"target", {cam.target[0], cam.target[1], cam.target[2]}},
            {"distance", cam.distance},
        };
        snap["render"] = {
            {"point_size", ren.point_size},
            {"colormap_index", ren.colormap_index},
            {"point_shape", ren.point_shape},
            {"height_source", ren.height_source},
            {"color_source", ren.color_source},
            {"height_mult", ren.height_mult},
            {"value_clip", {
                {"enabled", ren.value_clip_enabled != 0},
                {"min", ren.value_clip_min},
                {"max", ren.value_clip_max},
            }},
        };
        snap["viewport"] = {
            {"width", vp.width},
            {"height", vp.height},
            {"frame_ready", vp.frame_ready},
        };
        *payload = snap.dump();
        return 0;
    });
    if (payload->empty()) return retain_cstr("{}");
    return retain_cstr(*payload);
}

const char* gs3d_engine_get_diagnostics_json(gs3d_engine* e) {
    if (e == nullptr) return retain_cstr("{}");
    auto payload = std::make_shared<std::string>();
    const int rc = e->host.invoke([e, payload](gs3d::ffi::HeadlessRenderKernel& k) {
        const auto vp = k.viewport_state();
        const auto gpu = k.gpu_diagnostics();
        const auto lod = k.lod_state();
        nlohmann::json diag;
        diag["id"] = "engine.diagnostics";
        diag["ready"] = k.has_dataset();
        // 数据集身份（**只读**，给 UI 标签用）。C-ABI 快照历史上只发 `ready`，
        // 而动作快照发 `has_dataset`：两个名字都得有，否则 Dart 侧
        // `diagnostics["has_dataset"]` 对真引擎永远为 null，“未加载”分支形同虚设
        // （本轮清单第 5 项核实过程中发现，比清单描述的更严重）。
        diag["has_dataset"] = k.has_dataset();
        diag["dataset_name"] = k.dataset_display_name();
        diag["dataset_kind"] = k.dataset_kind();
        diag["render"] = gs3d::ffi::render_state_json(k);
        if (k.has_dataset()) {
            const auto& header = k.dataset_header();
            diag["bounds"] = {{"min_x", header.origin_x + header.bbox_min_x},
                              {"max_x", header.origin_x + header.bbox_max_x},
                              {"min_y", header.origin_y + header.bbox_min_y},
                              {"max_y", header.origin_y + header.bbox_max_y}};
        }
        diag["point_count"] = lod.source_points;
        diag["last_error"] = k.last_error();
        diag["frame_ready"] = vp.frame_ready;
        diag["fps"] = vp.fps;
        // 纹理直呈不发布 RGBA 回读帧，视口计数覆盖两条渲染通路。
        diag["viewport"] = {
            {"width", vp.width},
            {"height", vp.height},
            {"frames_rendered", vp.frames_rendered},
        };
        diag["render_thread"] = true;
        diag["frame_sequence"] = e->host.frame_sequence();
        diag["frame_time_ms"] = e->host.last_render_ms();
        diag["lod"] = {
            {"source_points", lod.source_points},
            {"drawn_points", lod.drawn_points},
            {"gpu_points", lod.gpu_points},
            {"budget", lod.budget},
            {"level_index", lod.level_index},
            {"level_count", lod.level_count},
            {"estimated_spacing", lod.estimated_spacing},
            {"build_ms", lod.build_ms},
            {"upload_ms", lod.upload_ms},
            {"automatic_budget", lod.automatic_budget},
            {"tiles_available", lod.tiles_available},
            {"tile_count", lod.tile_count},
            {"tile_needed", lod.tile_needed},
            {"tile_resident", lod.tile_resident},
            {"tile_drawn_points", lod.tile_drawn_points},
            {"tile_uploaded_bytes_frame", lod.tile_uploaded_bytes_frame},
            {"tile_clip_active", lod.tile_clip_active},
            {"tiles_fully_resident", lod.tiles_fully_resident},
            {"tile_cover_view", lod.tile_cover_view},
            {"tile_below_threshold", lod.tile_below_threshold},
            {"tile_skipped_by_coverage", lod.tile_skipped_by_coverage},
        };
        diag["gpu"] = {
            {"name", gpu.name},
            {"type", gpu.type_label},
            {"uuid", gpu.uuid},
            {"profile", gpu.profile},
            {"selection", gpu.selection},
            {"api_version", gpu.api_version},
            {"driver_version", gpu.driver_version},
            {"memory_bytes", gpu.memory_bytes},
        };
        *payload = diag.dump();
        return 0;
    });
    if (payload->empty()) {
        nlohmann::json diag;
        diag["id"] = "engine.diagnostics";
        diag["ready"] = false;
        diag["render_thread"] = true;
        diag["frame_sequence"] = e->host.frame_sequence();
        diag["last_error"] = rc < 0 ? e->host.last_error() : std::string();
        *payload = diag.dump();
    }
    return retain_cstr(*payload);
}

const char* gs3d_engine_last_error(gs3d_engine* e) {
    if (e == nullptr) return gs3d_engine_last_global_error();
    auto kernel_error = std::make_shared<std::string>();
    const int rc = e->host.invoke([kernel_error](gs3d::ffi::HeadlessRenderKernel& k) {
        *kernel_error = k.last_error();
        return 0;
    });
    // 宿主（渲染线程）记录的错误最新：渲染线程内的失败不一定回到内核。
    const std::string host_error = e->host.last_error();
    if (rc == 0 && !host_error.empty()) return retain_cstr(host_error);
    if (rc == 0 && !kernel_error->empty()) return retain_cstr(*kernel_error);
    return retain_cstr(host_error);
}

uint64_t gs3d_engine_point_count(gs3d_engine* e) {
    if (e == nullptr) return 0;
    auto count = std::make_shared<std::uint64_t>(0);
    const int rc = e->host.invoke([count](gs3d::ffi::HeadlessRenderKernel& k) {
        *count = k.point_count();
        return 0;
    });
    return rc == 0 ? *count : 0;
}

#ifdef _WIN32
const char* gs3d_choose_document(const char* action, const char* suggested_name) {
    using namespace gs3d::platform;
    try {
        NativeFileDialogResult result;
        const std::string kind = action ? action : "";
        if (kind == "file") {
            result = choose_raw_data_file();
        } else if (kind == "folder") {
            result = choose_project_directory();
        } else if (kind == "csv" || kind == "ply") {
            result = choose_save_file_blocking(suggested_name ? suggested_name : "",
                                               "导出点云", kind);
        } else {
            result.error = "不支持的文件操作";
        }
        nlohmann::json reply = {{"error", result.error}, {"path", nullptr}};
        if (result.path) {
            const auto path = result.path->u8string();
            reply["path"] = std::string(path.begin(), path.end());
        }
        return retain_cstr(reply.dump());
    } catch (...) {
        return R"({"error":"无法打开系统文件对话框"})";
    }
}
#endif

const char* gs3d_engine_version(void) {
    return "0.3.0-engine";
}

}  // extern "C"

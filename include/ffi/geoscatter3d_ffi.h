#pragma once

#include <stdint.h>
#include <stdbool.h>

#if defined(_WIN32) || defined(__CYGWIN__)
    #ifdef GS3D_FFI_EXPORTS
        #define GS3D_FFI_API __declspec(dllexport)
    #else
        #define GS3D_FFI_API __declspec(dllimport)
    #endif
#else
    #if __GNUC__ >= 4
        #define GS3D_FFI_API __attribute__((visibility("default")))
    #else
        #define GS3D_FFI_API
    #endif
#endif

#ifdef __cplusplus
extern "C" {
#endif

#ifdef _WIN32
// 返回当前线程持有的 UTF-8 JSON，取消与错误分开表达。
GS3D_FFI_API const char* gs3d_choose_document(const char* action, const char* suggested_name);
#endif

typedef struct gs3d_engine gs3d_engine;

typedef struct gs3d_engine_config {
    const char* preferred_gpu_uuid; /* 可空 / "auto" */
    uint32_t viewport_width;
    uint32_t viewport_height;
    const char* shader_dir;         /* 可空：含 point.vert.spv / point.frag.spv */
    int32_t enable_validation;
} gs3d_engine_config;

/// 创建失败返回 NULL；错误见 gs3d_engine_last_global_error()。
GS3D_FFI_API const char* gs3d_engine_last_global_error(void);
GS3D_FFI_API gs3d_engine* gs3d_engine_create(const gs3d_engine_config* cfg);
/// 简化入口：默认 GPU / 默认 shader 相对路径 / 关闭 validation。
GS3D_FFI_API gs3d_engine* gs3d_engine_create_simple(uint32_t width, uint32_t height);
GS3D_FFI_API void gs3d_engine_destroy(gs3d_engine* e);

GS3D_FFI_API int32_t gs3d_engine_load_dataset(gs3d_engine* e, const char* path);
GS3D_FFI_API int32_t gs3d_engine_load_sample(gs3d_engine* e);

/// 生成内置合成地形（基准/压力测试）：point_count 取接近的完全平方数。
/// 用于在真机/桌面上验证大规模数据的 LOD 与帧预算，不参与生产数据流。
GS3D_FFI_API int32_t gs3d_engine_load_synthetic(
    gs3d_engine* e, uint64_t point_count);

/// 每帧绘制点预算（0 = 按视口自动）；决定 LOD 选层。
GS3D_FFI_API int32_t gs3d_engine_set_point_budget(
    gs3d_engine* e, uint64_t max_points);

/* ── 平台 surface（窗口呈现）：全部为 C ABI，不出现 Vulkan 类型 ──────────
 *
 * 平台适配层负责把 HWND / ANativeWindow 变成原生 surface 句柄：
 *   - instance_extensions 为创建 surface 所需的 instance 扩展名
 *     （如 "VK_KHR_win32_surface" / "VK_KHR_android_surface"）；
 *   - create_surface(instance, user_data, out_surface_handle) 返回 0 表示成功，
 *     out_surface_handle 填平台创建的 surface 句柄（内部会转成 VkSurfaceKHR）；
 *   - user_data 所有权属调用方，至少需活到回调返回。
 */
typedef struct gs3d_surface_provider {
    const char* const* instance_extensions;
    uint32_t instance_extension_count;
    int32_t (*create_surface)(
        void* instance, void* user_data, uint64_t* out_surface_handle);
    void* user_data;
} gs3d_surface_provider;

/// 附加平台 surface 并切到窗口呈现（内部重建上下文/交换链/present 管线）。
GS3D_FFI_API int32_t gs3d_engine_set_surface(
    gs3d_engine* e, const gs3d_surface_provider* provider,
    uint32_t width, uint32_t height);

/// 分离 surface，回到纯离屏回读路径。
GS3D_FFI_API int32_t gs3d_engine_clear_surface(gs3d_engine* e);

/// 渲染并呈递一帧到交换链（仅在附加 surface 后可用）。0 成功，-2 本帧跳过。
GS3D_FFI_API int32_t gs3d_engine_present_frame(gs3d_engine* e);

/// 当前是否处于窗口呈现模式。
GS3D_FFI_API int32_t gs3d_engine_has_surface(gs3d_engine* e);

/// 数据集总点数（源）与最近一帧实际绘制点数（LOD 后）。
GS3D_FFI_API uint64_t gs3d_engine_source_point_count(gs3d_engine* e);
GS3D_FFI_API uint64_t gs3d_engine_drawn_point_count(gs3d_engine* e);
GS3D_FFI_API int32_t gs3d_engine_unload_dataset(gs3d_engine* e);
GS3D_FFI_API int32_t gs3d_engine_resize(gs3d_engine* e, uint32_t w, uint32_t h);

GS3D_FFI_API int32_t gs3d_engine_set_point_size(gs3d_engine* e, float size);
/*
 * 渲染像素 / 逻辑像素之比（= 设备 dpr）。
 *
 * 零拷贝纹理通路按物理像素建交换链（点阵才能与屏幕 1:1、不吃合成器放大），
 * 但内核里所有「像素门槛」（瓦片最小投影尺寸、底图目标点距、自动点预算）都是
 * 按逻辑像素调优的。平台层拿到 dpr 后必须告知引擎，否则物理像素会让这些门槛
 * 整体偏大，选取的瓦片/层级越级（真机 10M fov=1.4° 实测瓦片层消失、整屏空）。
 * 回读路径（逻辑像素渲染）传 1.0。scale 非有限值或 <= 0 时返回非 0。
 */
GS3D_FFI_API int32_t gs3d_engine_set_view_scale(gs3d_engine* e, float scale);
GS3D_FFI_API int32_t gs3d_engine_set_colormap_index(gs3d_engine* e, int32_t index);
GS3D_FFI_API int32_t gs3d_engine_set_point_shape(gs3d_engine* e, int32_t shape);
GS3D_FFI_API int32_t gs3d_engine_set_value_clip(
    gs3d_engine* e, int32_t enabled, float min_v, float max_v);
/// source: 0=Z, 1=Value
GS3D_FFI_API int32_t gs3d_engine_set_height_source(gs3d_engine* e, int32_t source);
GS3D_FFI_API int32_t gs3d_engine_set_color_source(gs3d_engine* e, int32_t source);
GS3D_FFI_API int32_t gs3d_engine_set_height_exaggeration(gs3d_engine* e, float mult);
GS3D_FFI_API int32_t gs3d_engine_set_background(
    gs3d_engine* e, float r, float g, float b, float a);
/// format: "ply" | "csv"
GS3D_FFI_API int32_t gs3d_engine_export(
    gs3d_engine* e, const char* path, const char* format);

/// 屏幕坐标拾取：使用 engine 当前相机 VP。命中填 [x,y,z,value] 返回 1，未命中 0，错误负。
GS3D_FFI_API int32_t gs3d_engine_pick_point(
    gs3d_engine* e, float screen_x, float screen_y,
    float tolerance_px, float* out_point_xyzv);

/// Gizmo 预设轴 0..5（-X/+X/-Y/+Y/+Z/-Z）。
GS3D_FFI_API int32_t gs3d_engine_gizmo_axis(gs3d_engine* e, int32_t axis);

/// 清空帧缓存并重建点云上传（单进程软复位）。
GS3D_FFI_API int32_t gs3d_engine_clear_tile_cache(gs3d_engine* e);

/// 当前帧编码 PNG；未渲染过返回 -2。
GS3D_FFI_API int32_t gs3d_engine_read_frame_png(
    gs3d_engine* e, uint8_t* out, uint32_t max_bytes, uint32_t* out_len);

GS3D_FFI_API int32_t gs3d_engine_set_camera_look_at(
    gs3d_engine* e,
    float pos_x, float pos_y, float pos_z,
    float tgt_x, float tgt_y, float tgt_z,
    float up_x, float up_y, float up_z);
GS3D_FFI_API int32_t gs3d_engine_reset_camera(gs3d_engine* e);
/// 增量相机：rotate 与 pan 互斥；scroll_y 为滚轮刻度。
GS3D_FFI_API int32_t gs3d_engine_camera_input(
    gs3d_engine* e,
    float rotate_dx, float rotate_dy,
    float pan_dx, float pan_dy, float scroll_y);

/*
 * 语义命令层（ActionRegistry）——见 docs/architecture-target.md §2。
 * 名字、参数 schema、执行线程亲和与成功判据只在 C++ 注册表里定义一次；
 * FFI / TCP 控制面 / MCP / CLI 都是它的传输。新增动作只需在宿主注册，
 * 不需要在 Dart 或传输侧再加一份分支。
 *
 * 返回值均为进程/线程内保留的 JSON 文本，调用方不得释放，下次同类调用即失效。
 * 未就绪/句柄为空时返回 {"ok":false,"error":...}。
 */
/// 动作清单：{"ok":true,"actions":[{"name","summary","affinity"}]}
GS3D_FFI_API const char* gs3d_engine_actions_list(gs3d_engine* e);
/// 单个动作描述（含 params_schema）：{"ok":true,"action":{...}}；未知动作 ok=false。
GS3D_FFI_API const char* gs3d_engine_action_describe(
    gs3d_engine* e, const char* name);
/// 执行动作：params_json 为 JSON 对象文本（NULL 视为 {}）。
GS3D_FFI_API const char* gs3d_engine_action_execute(
    gs3d_engine* e, const char* name, const char* params_json);

/// 控制面端点（发现用）：{"enabled":bool,"endpoint":{"pid","port","transport"}}。
/// 仅当控制面已启动（环境变量或显式 control_start）时 enabled=true。
GS3D_FFI_API const char* gs3d_engine_control_endpoint(gs3d_engine* e);

/// 显式启动本地控制面（127.0.0.1 TCP + 换行分隔 JSON-RPC）。
/// [port] 为 0 时由系统分配；[endpoint_path] 为 NULL 时写 tmp/gs3d-control.json。
/// 返回端点 JSON 文本（同上），失败时 enabled=false 并带 error。幂等。
GS3D_FFI_API const char* gs3d_engine_control_start(
    gs3d_engine* e, uint16_t port, const char* endpoint_path);

/// 停止控制面并删除端点文件（幂等；引擎销毁时自动调用）。
GS3D_FFI_API void gs3d_engine_control_stop(gs3d_engine* e);
GS3D_FFI_API int32_t gs3d_engine_control_quit_requested(gs3d_engine* e);

/// 渲染一帧离屏 RGBA8（同步兼容路径，调用线程阻塞在渲染线程上）。
/// 成功后 out_w/out_h 有效。新前端应改用 request_frame + read_frame_rgba。
GS3D_FFI_API int32_t gs3d_engine_render_rgba(
    gs3d_engine* e, uint8_t* out_rgba, uint32_t max_bytes,
    uint32_t* out_w, uint32_t* out_h);

/// 请求渲染线程异步绘制一帧；已有帧在渲染中时合并请求。
/// 返回 0 表示请求已受理或已被合并，负值为失败。
GS3D_FFI_API int32_t gs3d_engine_request_frame(gs3d_engine* e);

/// 同步绘制一帧：调用线程等渲染线程画完并发布。
/// 返回 0 = 已发布新帧，1 = 静止跳过（画面无变化），负值 = 失败。
///
/// 与 request_frame 的取舍：异步通路是「本帧请求、下帧才读」，每个交互白送
/// 一个垂直同步；同步通路把这段延迟收回来，代价是调用线程阻塞一次绘制。
/// **只用于回读通路**——纹理呈现通路的 present 有 100 ms 的 acquire 超时。
GS3D_FFI_API int32_t gs3d_engine_render_frame_sync(gs3d_engine* e);

/// 零拷贝呈现能力探测（JSON 文本，调用方不得释放，下次同类调用即失效）。
///
/// 返回驱动是否支持 Vulkan↔D3D11 外部内存 / 关键互斥量 / 外部信号量。
/// `d3d11_import_supported` 为 true 只代表**驱动支持**，不代表当前 VkDevice
/// 已申请这些扩展；`enabled` 才是实际启用的名字。
GS3D_FFI_API const char* gs3d_engine_present_capabilities(gs3d_engine* e);

/* ── 零拷贝呈现（Windows，可选，默认关闭）────────────────────────────────
 *
 * 打开方式：环境变量 GS3D_PRESENT_ZEROCOPY=1，**且**驱动支持
 * VK_KHR_external_memory_win32 / VK_KHR_win32_keyed_mutex /
 * VK_KHR_external_semaphore_win32（用 gs3d_engine_present_capabilities 查询）。
 *
 * 用法：enable →（每帧渲染后）copy → info 取 NT 句柄交给
 * FlutterDesktopTextureRegistrar（kFlutterDesktopGpuSurfaceTypeDxgiSharedHandle）。
 *
 * 任何一步失败都只返回负值，**不影响**回读通路——调用方必须能退回。
 */

/// 创建/重建可导出的共享纹理。0 成功；-1 未启用（环境变量未开）；
/// -2 前置条件缺失；-3 驱动或分配失败（见 gs3d_engine_last_error）。
GS3D_FFI_API int32_t gs3d_engine_external_present_enable(gs3d_engine* e);

/// 把最近一帧的颜色附件拷进共享纹理（提交并等待完成）。
GS3D_FFI_API int32_t gs3d_engine_external_present_copy(gs3d_engine* e);

/// 零拷贝通路的每帧入口：一次调用里「出帧 + 拷进共享纹理」。
/// 返回 0 = 已写入；1 = 静止跳过（画面无变化，不必重传）；负值 = 失败。
GS3D_FFI_API int32_t gs3d_engine_render_frame_external(gs3d_engine* e);

/// 共享纹理信息：{"ok":true,"width","height","format","shared_handle"}。
/// 文本由调用线程持有，下次同类调用即失效；调用方不得释放。
GS3D_FFI_API const char* gs3d_engine_external_present_info(gs3d_engine* e);

/// 把共享纹理回读到主机缓冲（自检：验证导出的内存真的可读且内容正确）。
GS3D_FFI_API int32_t gs3d_engine_external_present_read_back(
    gs3d_engine* e, uint8_t* out_rgba, uint32_t max_bytes);

/// 拷贝最近一次完成的帧（不触发 Vulkan、不等待渲染）。
/// 0 成功；-1 容量不足（仍回填实际宽高，调用方扩容重试）；-2 尚无帧。
/// out_stride/out_sequence 可为 NULL。
GS3D_FFI_API int32_t gs3d_engine_read_frame_rgba(
    gs3d_engine* e, uint8_t* out_rgba, uint32_t max_bytes,
    uint32_t* out_w, uint32_t* out_h,
    uint32_t* out_stride, uint64_t* out_sequence);

/// 已发布帧序号（每次成功渲染递增）；无帧时为 0。
GS3D_FFI_API uint64_t gs3d_engine_frame_sequence(gs3d_engine* e);

/// 最近一帧在渲染线程上的耗时（毫秒，含 GPU 提交与回读）。
GS3D_FFI_API double gs3d_engine_last_render_ms(gs3d_engine* e);
GS3D_FFI_API const char* gs3d_engine_get_snapshot_json(gs3d_engine* e);
GS3D_FFI_API const char* gs3d_engine_get_diagnostics_json(gs3d_engine* e);
GS3D_FFI_API const char* gs3d_engine_last_error(gs3d_engine* e);
GS3D_FFI_API uint64_t gs3d_engine_point_count(gs3d_engine* e);

GS3D_FFI_API const char* gs3d_engine_version(void);

#ifdef __cplusplus
}
#endif

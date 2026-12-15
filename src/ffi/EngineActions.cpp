#include "EngineActions.hpp"

#include "control/Base64.hpp"
#include "data/RegionStats.hpp"
#include "ffi/HeadlessRenderKernel.hpp"

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <initializer_list>
#include <string>
#include <span>
#include <vector>

namespace gs3d::ffi {

std::optional<control::CapturedImage> capture_viewport(EngineHost& host, bool redraw) {
    control::CapturedImage image;
    const int rc = host.invoke([&](HeadlessRenderKernel& kernel) {
        if (!kernel.has_dataset()) return -1;
        const auto vp = kernel.viewport_state();
        image.width = vp.width;
        image.height = vp.height;
        const auto pixels = static_cast<std::uint64_t>(vp.width) * vp.height;
        if (pixels == 0 || pixels > 64u * 1024u * 1024u) return -1;
        // 同一任务内取尺寸、读 GPU 暂存区并编码，避免中途发生视口调整。
        const auto bytes = static_cast<std::uint32_t>(pixels * 4);
        image.png_bytes.resize(bytes + bytes / 64 + 65536);
        if (redraw && kernel.render_rgba(image.png_bytes.data(), bytes,
                                        &image.width, &image.height) != 0) return -1;
        std::uint32_t length = 0;
        if (kernel.encode_last_frame_png(image.png_bytes.data(),
                static_cast<std::uint32_t>(image.png_bytes.size()), &length) != 0) return -1;
        image.png_bytes.resize(length);
        return 0;
    });
    if (rc != 0 || image.png_bytes.empty()) return std::nullopt;
    return image;
}

nlohmann::json render_state_json(const HeadlessRenderKernel& kernel) {
    const auto render = kernel.render_state();
    return {
        {"point_size", render.point_size},
        {"colormap_index", render.colormap_index},
        {"point_shape", render.point_shape},
        {"color_min", render.color_min},
        {"color_max", render.color_max},
        {"height_mult", render.height_mult},
        {"height_source", render.height_source},
        {"color_source", render.color_source},
        {"background", render.background},
        {"value_clip_enabled", render.value_clip_enabled != 0},
        {"value_clip_min", render.value_clip_min},
        {"value_clip_max", render.value_clip_max},
    };
}

namespace {

using command::ActionResult;
using command::ActionSpec;
using command::ThreadAffinity;

/// 参数读取失败：写进 result 的 code/error，调用方直接返回。
bool fail(ActionResult& result, std::string code, std::string message) {
    result.ok = false;
    result.code = std::move(code);
    result.error = std::move(message);
    return false;
}

/// 取有限浮点；缺省 default_value，类型/取值非法时写错误。
bool read_number(
    const nlohmann::json& params,
    const char* key,
    double default_value,
    double& out,
    ActionResult& result
) {
    if (!params.is_object() || !params.contains(key)) {
        out = default_value;
        return true;
    }
    const auto& value = params[key];
    if (!value.is_number()) {
        return fail(
            result, "invalid_params",
            std::string(key) + " must be a number"
        );
    }
    const double typed = value.get<double>();
    if (!std::isfinite(typed)) {
        return fail(
            result, "invalid_params", std::string(key) + " must be finite"
        );
    }
    out = typed;
    return true;
}

bool read_int(
    const nlohmann::json& params,
    const char* key,
    long long default_value,
    long long& out,
    ActionResult& result
) {
    if (!params.is_object() || !params.contains(key)) {
        out = default_value;
        return true;
    }
    const auto& value = params[key];
    if (!value.is_number_integer()) {
        return fail(
            result, "invalid_params", std::string(key) + " must be an integer"
        );
    }
    out = value.get<long long>();
    return true;
}

bool read_string(
    const nlohmann::json& params,
    const char* key,
    std::string& out,
    ActionResult& result,
    bool required = true
) {
    if (!params.is_object() || !params.contains(key)) {
        if (!required) return true;
        return fail(
            result, "invalid_params",
            std::string("missing required parameter ") + key
        );
    }
    const auto& value = params[key];
    if (!value.is_string()) {
        return fail(
            result, "invalid_params", std::string(key) + " must be a string"
        );
    }
    out = value.get<std::string>();
    if (out.empty()) {
        return fail(
            result, "invalid_params", std::string(key) + " must not be empty"
        );
    }
    return true;
}

/// 读 [x,y,z] 数组（也接受 {"x":..,"y":..,"z":..}）。
bool read_vec3(
    const nlohmann::json& params,
    const char* key,
    float (&out)[3],
    ActionResult& result
) {
    if (!params.is_object() || !params.contains(key)) {
        return fail(
            result, "invalid_params",
            std::string("missing required parameter ") + key
        );
    }
    const auto& value = params[key];
    double components[3] = {0.0, 0.0, 0.0};
    if (value.is_array()) {
        if (value.size() != 3) {
            return fail(
                result, "invalid_params",
                std::string(key) + " must have exactly 3 numbers"
            );
        }
        for (std::size_t i = 0; i < 3; ++i) {
            if (!value[i].is_number()) {
                return fail(
                    result, "invalid_params",
                    std::string(key) + " must contain numbers"
                );
            }
            components[i] = value[i].get<double>();
        }
    } else if (value.is_object()) {
        for (std::size_t i = 0; i < 3; ++i) {
            const char* axis = i == 0 ? "x" : (i == 1 ? "y" : "z");
            if (!value.contains(axis) || !value[axis].is_number()) {
                return fail(
                    result, "invalid_params",
                    std::string(key) + " object requires numeric x/y/z"
                );
            }
            components[i] = value[axis].get<double>();
        }
    } else {
        return fail(
            result, "invalid_params",
            std::string(key) + " must be [x,y,z] or {x,y,z}"
        );
    }
    for (std::size_t i = 0; i < 3; ++i) {
        if (!std::isfinite(components[i])) {
            return fail(
                result, "invalid_params", std::string(key) + " must be finite"
            );
        }
        out[i] = static_cast<float>(components[i]);
    }
    return true;
}

nlohmann::json vec3_json(float x, float y, float z) {
    return nlohmann::json::array({x, y, z});
}

/// 统一渲染线程投递：rc<0 时用内核错误信息填充 result。
ActionResult run_on_render_thread(
    EngineHost& host, const std::function<int(HeadlessRenderKernel&)>& command
) {
    ActionResult result;
    std::string detail;
    const int rc = host.invoke([&](HeadlessRenderKernel& kernel) {
        const int status = command(kernel);
        if (status != 0) detail = kernel.last_error();
        return status;
    });
    result.ok = rc == 0;
    if (!result.ok && !detail.empty()) {
        result.code = "rejected";
        result.error = std::move(detail);
    } else if (!result.ok) {
        result.code = rc == -2 ? "internal" : "rejected";
        result.error = rc == -2 ? "engine is not running"
                                : "render thread rejected the action (code " +
                                      std::to_string(rc) + ")";
    }
    return result;
}

nlohmann::json camera_state_json(const HeadlessRenderKernel& kernel) {
    const auto camera = kernel.camera_state();
    return {
        {"position",
         vec3_json(camera.position[0], camera.position[1], camera.position[2])},
        {"target",
         vec3_json(camera.target[0], camera.target[1], camera.target[2])},
        {"azimuth_deg", camera.azimuth_deg},
        {"elevation_deg", camera.elevation_deg},
        {"distance", camera.distance},
        {"fov_y_degrees", camera.fov_y_degrees},
    };
}

nlohmann::json viewport_state_json(const HeadlessRenderKernel& kernel) {
    const auto viewport = kernel.viewport_state();
    return {
        {"width", viewport.width},
        {"height", viewport.height},
        {"frame_ready", viewport.frame_ready},
        {"fps", viewport.fps},
        /*
         * present_surface：内核是否已附加平台 surface（窗口呈现上下文）。
         * true  -> 帧直接进交换链呈现；
         * false -> 帧只存在于离屏回读缓冲，由前台逐帧上传（ RGBA 回读通路）。
         * 这是回答「为什么显示帧率上不去 / 现在走哪条呈现通路」的唯一原生真相；
         * fps 只反映显示器节拍（vsync 封顶），不反映渲染成本。
         */
        {"present_surface", kernel.has_surface()},
        /*
         * 把「画」与「搬」分开报：gpu_wait 是 GPU 在工作，copy_out 是字节在拷。
         * 没有这两个数，只能从 fps 反推瓶颈，而 fps 本身被 vsync 封顶。
         */
        {"gpu_wait_ms", viewport.gpu_wait_ms},
        {"copy_out_ms", viewport.copy_out_ms},
        {"copy_read_ms", viewport.copy_read_ms},
        {"copy_keep_ms", viewport.copy_keep_ms},
        {"readback_bytes", viewport.readback_bytes},
        // 单调帧数：静止时它不增 = 真的没重画；fps 和瞬时耗时做不到这件事。
        {"frames_rendered", viewport.frames_rendered},
    };
}

bool register_one(
    command::ActionRegistry& actions, ActionSpec spec, command::ActionHandler handler
) {
    spec.affinity = ThreadAffinity::render;
    /*
     * 走声明+绑定两步而不是 register_action(spec, handler) 一步到位：
     * 引擎自己就是“先安装契约、再绑执行体”的第一个客户，机制因此是承重的，
     * 而不是留给假想宿主的旁门。名字必须在 move 之前取（同 emplace 那个坑）；
     * handler 为空时 bind 会失败，整项注册失败→引擎创建报错，不会留半截契约。
     */
    const std::string name = spec.name;
    if (!actions.declare(std::move(spec))) return false;
    return actions.bind(name, std::move(handler));
}

/// {"字段","类型"} 列表 → {字段:{"type":类型}}；状态字段几乎都是标量。
nlohmann::json state_props(
    std::initializer_list<std::pair<const char*, const char*>> fields
) {
    nlohmann::json out = nlohmann::json::object();
    for (const auto& [key, type] : fields) {
        out[key] = {{"type", type}};
    }
    return out;
}

/// 类型并集，如 {"array","null"}：拾取未命中时字段为 null 而非缺失。
nlohmann::json type_union(std::initializer_list<const char*> types) {
    nlohmann::json out = nlohmann::json::array();
    for (const char* type : types) out.push_back(type);
    return out;
}

/// 定长数值数组（坐标、颜色、直方图）。fixed_size 为 0 时不限长度。
nlohmann::json number_array(
    std::size_t fixed_size = 0, const char* items_type = "number"
) {
    nlohmann::json schema{
        {"type", "array"}, {"items", {{"type", items_type}}}};
    if (fixed_size > 0) {
        schema["minItems"] = fixed_size;
        schema["maxItems"] = fixed_size;
    }
    return schema;
}

/*
 * 构造动作描述。
 *
 * state_properties 描述 result.state 的真实字段，evidence_properties 描述
 * result.evidence（只有产出证据的动作才传）。result_schema 由
 * command::envelope_schema 从信封形状推导——手写两边一定会漂，所以不给手写
 * 的机会。handler 实际写入的字段必须与此处声明一致：tools/call 会按它校验
 * structuredContent（见 command::validate_envelope_state）。
 */
ActionSpec make_spec(
    std::string name,
    std::string summary,
    nlohmann::json params_schema,
    nlohmann::json state_properties,
    nlohmann::json evidence_properties = nlohmann::json(nullptr)
) {
    ActionSpec spec;
    spec.name = std::move(name);
    spec.summary = std::move(summary);
    spec.params_schema = std::move(params_schema);
    spec.result_schema = evidence_properties.is_null()
        ? command::envelope_schema(
              command::object_schema(std::move(state_properties))
          )
        : command::envelope_schema(
              command::object_schema(std::move(state_properties)),
              command::object_schema(std::move(evidence_properties))
          );
    return spec;
}

/// pick.point 的 state：未命中时 point 为 null（而不是缺字段），
/// 让 agent 能区分"查过了没有点"和"查询失败"。
nlohmann::json pick_point_state_props() {
    nlohmann::json props = state_props({{"hit", "boolean"}});
    props["screen"] = number_array(2);
    props["point"] = nlohmann::json{{"type", type_union({"array", "null"})}};
    return props;
}

/// measure.region_stats 的 state：标量摘要 + 5 档直方图 + 回显矩形。
nlohmann::json region_stats_state_props() {
    nlohmann::json props = state_props({
        {"source", "string"},
        {"count", "integer"},
        {"mean", "number"},
        {"min", "number"},
        {"max", "number"},
        {"std_dev", "number"}
    });
    props["histogram"] = number_array(5, "integer");
    props["rect"] = command::object_schema(state_props({
        {"min_x", "number"},
        {"max_x", "number"},
        {"min_y", "number"},
        {"max_y", "number"}
    }));
    return props;
}

/// 相机位姿子状态：必须与 camera_state_json() 的返回形状逐字段一致。
/// diagnostics.get 与 camera.gizmo_axis 共用一份，避免两处各写一遍然后各自漂。
nlohmann::json camera_state_props() {
    nlohmann::json camera = state_props({
        {"azimuth_deg", "number"},
        {"elevation_deg", "number"},
        {"distance", "number"},
        {"fov_y_degrees", "number"}
    });
    camera["position"] = number_array(3);
    camera["target"] = number_array(3);
    return camera;
}

/// diagnostics.get 的 state：四个子状态 + 数据集身份。字段名必须与
/// camera_state_json()/render_state_json()/viewport_state_json() 一致，
/// 真机 E2E 会把实际返回的键与这份声明逐一对账。
nlohmann::json diagnostics_state_props() {
    nlohmann::json props = state_props({
        {"has_dataset", "boolean"},
        // 只读身份：文件名（bundle 为用户选的目录名；合成/示例为空）与类型
        // file|sample|synthetic。UI 标签以此为准，不再缓存“自己装载过的那个路径”，
        // 否则外部进程（TCP/MCP）换数据集后标签会停在旧名字（清单第 5 项）。
        {"dataset_name", "string"},
        {"dataset_kind", "string"},
    });

    props["camera"] = command::object_schema(camera_state_props());

    props["render"] = command::object_schema(state_props({
        {"point_size", "number"},
        {"colormap_index", "integer"},
        {"point_shape", "integer"},
        {"color_min", "number"},
        {"color_max", "number"},
        {"height_mult", "number"},
        {"height_source", "integer"},
        {"color_source", "integer"},
        {"value_clip_enabled", "boolean"},
        {"value_clip_min", "number"},
        {"value_clip_max", "number"}
    }));
    props["render"]["properties"]["background"] = number_array(4);
    props["viewport"] = command::object_schema(state_props({
        {"width", "integer"},
        {"height", "integer"},
        {"frame_ready", "boolean"},
        {"fps", "number"},
        // 帧耗时与呈现通路：没有这两个字段，控制面就只能看到被 vsync 封顶的
        // fps，无法判断单帧成本与实际呈现通路（见 viewport_state_json）。
        {"present_surface", "boolean"},
        {"frame_time_ms", "number"},
        {"gpu_wait_ms", "number"},
        {"copy_out_ms", "number"},
        // 两次整帧 memcpy 分开计时 + 实际字节量：才能算出有效带宽、
        // 判断瓶颈是不是「CPU 读 write-combined 映射内存」。
        {"copy_read_ms", "number"},
        {"copy_keep_ms", "number"},
        {"readback_bytes", "integer"},
        {"frames_rendered", "integer"},
        {"publish_ms", "number"},
        {"to_ui_ms", "number"}
    }));
    props["lod"] = command::object_schema(state_props({
        {"level_index", "integer"},
        {"level_count", "integer"},
        {"source_points", "integer"},
        {"drawn_points", "integer"},
        {"budget", "integer"}
    }));
    return props;
}

/// 相机族：input / reset / look_at。
bool register_camera_actions(
    command::ActionRegistry& actions, EngineHost& host) {
    if (!register_one(
            actions,
            make_spec(
                "camera.input", "增量相机输入：旋转/平移/滚轮（rotate 与 pan 互斥）",
                {
                    {"type", "object"},
                    {"properties",
                     {{"rotDx", {{"type", "number"}}},
                      {"rotDy", {{"type", "number"}}},
                      {"panDx", {{"type", "number"}}},
                      {"panDy", {{"type", "number"}}},
                      {"scrollY", {{"type", "number"}}}}},
                    {"additionalProperties", false},
                },
                state_props({{"applied", "boolean"}})
            ),
            [&host](const nlohmann::json& params) {
                ActionResult result;
                double rot_dx = 0, rot_dy = 0, pan_dx = 0, pan_dy = 0;
                double scroll_y = 0;
                if (!read_number(params, "rotDx", 0, rot_dx, result) ||
                    !read_number(params, "rotDy", 0, rot_dy, result) ||
                    !read_number(params, "panDx", 0, pan_dx, result) ||
                    !read_number(params, "panDy", 0, pan_dy, result) ||
                    !read_number(params, "scrollY", 0, scroll_y, result)) {
                    return result;
                }
                result = run_on_render_thread(
                    host, [=](HeadlessRenderKernel& k) {
                        return k.camera_input(
                            static_cast<float>(rot_dx),
                            static_cast<float>(rot_dy),
                            static_cast<float>(pan_dx),
                            static_cast<float>(pan_dy),
                            static_cast<float>(scroll_y)
                        );
                    }
                );
                result.state = {{"applied", result.ok}};
                return result;
            }
        )) {
        return false;
    }

    if (!register_one(
            actions,
            make_spec(
                "camera.reset", "把相机复位到当前数据集包围盒",
                {{"type", "object"}, {"properties", nlohmann::json::object()}},
                state_props({{"applied", "boolean"}})
            ),
            [&host](const nlohmann::json&) {
                ActionResult result = run_on_render_thread(
                    host, [](HeadlessRenderKernel& k) {
                        k.reset_camera_to_bounds();
                        return 0;
                    }
                );
                result.state = {{"applied", result.ok}};
                return result;
            }
        )) {
        return false;
    }

    if (!register_one(
            actions,
            make_spec(
                "camera.gizmo_axis",
                "相机预置视角（0..5 = -X/+X/-Y/+Y/-Z/+Z，导航球点击同源）。"
                "副作用：改变相机位姿",
                {
                    {"type", "object"},
                    {"properties", {{"axis", {{"type", "integer"},
                                             {"minimum", 0},
                                             {"maximum", 5}}}}},
                    {"required", nlohmann::json::array({"axis"})},
                },
                {{"applied", {{"type", "boolean"}}},
                 {"axis", {{"type", "integer"}}},
                 {"camera", command::object_schema(camera_state_props())}}
            ),
            [&host](const nlohmann::json& params) {
                ActionResult result;
                long long axis = -1;
                if (!read_int(params, "axis", -1, axis, result)) return result;
                // 越界一律拒绝，不夹到最近合法值：静默改成别的视角会让
                // agent 以为自己请求的那一 view 已经生效。
                if (axis < 0 || axis > 5) {
                    fail(result, "invalid_params", "axis must be 0..5");
                    return result;
                }
                nlohmann::json camera = nlohmann::json::object();
                const int rc = host.invoke([&](HeadlessRenderKernel& k) {
                    const int code = k.gizmo_axis(static_cast<int>(axis));
                    if (code == 0) camera = camera_state_json(k);
                    return code;
                });
                result.ok = rc == 0;
                if (!result.ok) {
                    fail(
                        result,
                        rc == -2 ? "internal" : "rejected",
                        rc == -2 ? "engine is not running"
                                 : "gizmo_axis rejected (code " +
                                       std::to_string(rc) + ")"
                    );
                    return result;
                }
                // 回读提交后的相机位姿，agent 可直接验证"真的换视角了"。
                result.state = {{"applied", true},
                                {"axis", axis},
                                {"camera", std::move(camera)}};
                return result;
            }
        )) {
        return false;
    }

    return register_one(
        actions,
        make_spec(
            "camera.look_at", "把相机放到指定位置看向目标点",
            {
                {"type", "object"},
                {"properties",
                 {{"position", {{"type", "array"}, {"items", {{"type", "number"}}},
                                {"minItems", 3}, {"maxItems", 3}}},
                  {"target", {{"type", "array"}, {"items", {{"type", "number"}}},
                              {"minItems", 3}, {"maxItems", 3}}},
                  {"up", {{"type", "array"}, {"items", {{"type", "number"}}},
                          {"minItems", 3}, {"maxItems", 3}}}}},
                {"required", nlohmann::json::array({"position", "target"})},
            },
            state_props({{"applied", "boolean"}})
        ),
        [&host](const nlohmann::json& params) {
            ActionResult result;
            float position[3] = {0, 0, 0};
            float target[3] = {0, 0, 0};
            float up[3] = {0, 1, 0};
            if (!read_vec3(params, "position", position, result) ||
                !read_vec3(params, "target", target, result)) {
                return result;
            }
            if (params.contains("up") && !read_vec3(params, "up", up, result)) {
                return result;
            }
            result = run_on_render_thread(
                host, [=](HeadlessRenderKernel& k) {
                    k.set_camera_look_at(
                        position[0], position[1], position[2],
                        target[0], target[1], target[2],
                        up[0], up[1], up[2]
                    );
                    return 0;
                }
            );
            result.state = {{"applied", result.ok}};
            return result;
        }
    );
}

/// 数据集族：load / load_sample / load_synthetic / unload / set_point_budget。
bool register_dataset_actions(
    command::ActionRegistry& actions, EngineHost& host) {
    if (!register_one(
            actions,
            make_spec(
                "dataset.load", "打开 CSV、DAT、GS3D 或数据包。副作用：读取调用方"
                    "指定的任意磁盘路径，并重建 GPU 资源",
                {
                    {"type", "object"},
                    {"properties", {{"path", {{"type", "string"}}}}},
                    {"required", nlohmann::json::array({"path"})},
                },
                state_props({{"applied", "boolean"}, {"path", "string"}})
            ),
            [&host](const nlohmann::json& params) {
                ActionResult result;
                std::string path;
                if (!read_string(params, "path", path, result)) return result;
                result = run_on_render_thread(
                    host, [&path](HeadlessRenderKernel& k) {
                        return k.load_dataset(path);
                    }
                );
                result.state = {{"applied", result.ok}, {"path", path}};
                return result;
            }
        )) {
        return false;
    }

    if (!register_one(
            actions,
            make_spec(
                "dataset.load_sample", "加载内置示例数据集",
                {{"type", "object"}, {"properties", nlohmann::json::object()}},
                state_props({{"applied", "boolean"}})
            ),
            [&host](const nlohmann::json&) {
                ActionResult result = run_on_render_thread(
                    host,
                    [](HeadlessRenderKernel& k) { return k.load_sample(); }
                );
                result.state = {{"applied", result.ok}};
                return result;
            }
        )) {
        return false;
    }

    if (!register_one(
            actions,
            make_spec(
                "dataset.load_synthetic",
                "生成合成地形（基准/压力测试）。副作用：长耗时（按点数生成 + 上传），"
                "并替换当前数据集",
                {
                    {"type", "object"},
                    {"properties", {{"point_count", {{"type", "integer"},
                                                     {"minimum", 1}}}}},
                    {"required", nlohmann::json::array({"point_count"})},
                },
                state_props({{"applied", "boolean"}, {"point_count", "integer"}})
            ),
            [&host](const nlohmann::json& params) {
                ActionResult result;
                long long point_count = 0;
                if (!read_int(params, "point_count", 0, point_count, result)) {
                    return result;
                }
                if (point_count <= 0) {
                    fail(result, "invalid_params", "point_count must be positive");
                    return result;
                }
                result = run_on_render_thread(
                    host, [point_count](HeadlessRenderKernel& k) {
                        return k.load_synthetic(
                            static_cast<std::uint64_t>(point_count)
                        );
                    }
                );
                result.state = {{"applied", result.ok},
                                {"point_count", point_count}};
                return result;
            }
        )) {
        return false;
    }

    if (!register_one(
            actions,
            make_spec(
                "dataset.set_point_budget",
                "设置 GPU 点预算（0=自动）。副作用：直接影响显存占用与"
                "LOD/瓦片选取粒度，过大会拖慢上传、过小会丢细节",
                {
                    {"type", "object"},
                    {"properties", {{"max_points", {{"type", "integer"},
                                                    {"minimum", 0}}}}},
                    {"required", nlohmann::json::array({"max_points"})},
                },
                state_props({{"budget", "integer"},
                             {"automatic_budget", "boolean"}})
            ),
            [&host](const nlohmann::json& params) {
                ActionResult result;
                long long max_points = -1;
                if (!read_int(params, "max_points", -1, max_points, result)) {
                    return result;
                }
                if (max_points < 0) {
                    fail(
                        result, "invalid_params",
                        "max_points must be >= 0 (0 = automatic)"
                    );
                    return result;
                }
                long long effective = 0;
                bool automatic = false;
                const int rc = host.invoke([&](HeadlessRenderKernel& k) {
                    k.set_point_budget(
                        static_cast<std::uint64_t>(max_points)
                    );
                    const auto lod = k.lod_state();
                    effective = static_cast<long long>(lod.budget);
                    automatic = lod.automatic_budget;
                    return 0;
                });
                result.ok = rc == 0;
                if (!result.ok) {
                    fail(result, "internal", "engine is not running");
                    return result;
                }
                result.state = {{"budget", effective},
                                {"automatic_budget", automatic}};
                return result;
            }
        )) {
        return false;
    }

    return register_one(
        actions,
        make_spec(
            "dataset.unload",
            "卸载当前数据集（保留引擎）。副作用：释放 GPU 资源，"
            "后续渲染无点云",
            {{"type", "object"}, {"properties", nlohmann::json::object()}},
            state_props({{"applied", "boolean"}})
        ),
        [&host](const nlohmann::json&) {
            ActionResult result = run_on_render_thread(
                host, [](HeadlessRenderKernel& k) {
                    k.unload_dataset();
                    return 0;
                }
            );
            result.state = {{"applied", result.ok}};
            return result;
        }
    );
}

/// 渲染参数族。每个动作都回读提交后的 render_state，便于 agent 做前后对比。
bool register_render_actions(
    command::ActionRegistry& actions, EngineHost& host) {
    if (!register_one(
            actions,
            make_spec(
                "render.set_point_size", "设置点大小（像素）",
                {
                    {"type", "object"},
                    {"properties", {{"size", {{"type", "number"},
                                              {"exclusiveMinimum", 0}}}}},
                    {"required", nlohmann::json::array({"size"})},
                },
                state_props({{"point_size", "number"}})
            ),
            [&host](const nlohmann::json& params) {
                ActionResult result;
                double size = 1.0;
                if (!read_number(params, "size", 1.0, size, result)) {
                    return result;
                }
                if (size <= 0.0) {
                    fail(result, "invalid_params", "size must be positive");
                    return result;
                }
                result = run_on_render_thread(
                    host, [size](HeadlessRenderKernel& k) {
                        k.set_point_size(static_cast<float>(size));
                        return 0;
                    }
                );
                result.state = {{"point_size", size}};
                return result;
            }
        )) {
        return false;
    }

    if (!register_one(
            actions,
            make_spec(
                "render.set_colormap_index", "切换色表（索引由数据层定义）",
                {
                    {"type", "object"},
                    {"properties", {{"index", {{"type", "integer"},
                                               {"minimum", 0}, {"maximum", 9}}}}},
                    {"required", nlohmann::json::array({"index"})},
                },
                state_props({{"colormap_index", "integer"}})
            ),
            [&host](const nlohmann::json& params) {
                ActionResult result;
                long long index = 0;
                if (!read_int(params, "index", 0, index, result)) return result;
                if (index < 0 || index > 9) {
                    fail(result, "invalid_params", "index must be 0..9");
                    return result;
                }
                result = run_on_render_thread(
                    host, [index](HeadlessRenderKernel& k) {
                        k.set_colormap_index(static_cast<int>(index));
                        return 0;
                    }
                );
                result.state = {{"colormap_index", index}};
                return result;
            }
        )) {
        return false;
    }

    if (!register_one(
            actions,
            make_spec(
                "render.set_point_shape", "设置点形状（0-3）",
                {
                    {"type", "object"},
                    {"properties", {{"shape", {{"type", "integer"},
                                               {"minimum", 0}, {"maximum", 3}}}}},
                    {"required", nlohmann::json::array({"shape"})},
                },
                state_props({{"point_shape", "integer"}})
            ),
            [&host](const nlohmann::json& params) {
                ActionResult result;
                long long shape = 0;
                if (!read_int(params, "shape", 0, shape, result)) return result;
                if (shape < 0 || shape > 3) {
                    fail(result, "invalid_params", "shape must be 0..3");
                    return result;
                }
                result = run_on_render_thread(
                    host, [shape](HeadlessRenderKernel& k) {
                        k.set_point_shape(static_cast<int>(shape));
                        return 0;
                    }
                );
                result.state = {{"point_shape", shape}};
                return result;
            }
        )) {
        return false;
    }

    if (!register_one(
            actions,
            make_spec(
                "render.set_value_clip", "设置数值裁切区间",
                {
                    {"type", "object"},
                    {"properties",
                     {{"enabled", {{"type", "boolean"}}},
                      {"min", {{"type", "number"}}},
                      {"max", {{"type", "number"}}}}},
                },
                state_props({{"value_clip_enabled", "boolean"}, {"value_clip_min", "number"}, {"value_clip_max", "number"}})
            ),
            [&host](const nlohmann::json& params) {
                ActionResult result;
                if (params.contains("enabled") && !params["enabled"].is_boolean()) {
                    fail(result, "invalid_params", "enabled must be boolean");
                    return result;
                }
                const bool enabled = params.is_object() && params.value("enabled", false);
                double min_v = 0.0;
                double max_v = 1.0;
                if (!read_number(params, "min", 0.0, min_v, result) ||
                    !read_number(params, "max", 1.0, max_v, result)) {
                    return result;
                }
                if (min_v > max_v) {
                    fail(result, "invalid_params", "min must be <= max");
                    return result;
                }
                // 解除筛选时使用当前着色字段的全范围，向面板返还实际值。
                result = run_on_render_thread(
                    host, [&](HeadlessRenderKernel& k) {
                        k.set_value_clip(enabled, min_v, max_v);
                        const auto applied = k.render_state();
                        min_v = applied.value_clip_min;
                        max_v = applied.value_clip_max;
                        return 0;
                    }
                );
                if (result.ok) {
                    result.state = {{"value_clip_enabled", enabled},
                                    {"value_clip_min", min_v},
                                    {"value_clip_max", max_v}};
                }
                return result;
            }
        )) {
        return false;
    }

    if (!register_one(
            actions,
            make_spec(
                "render.set_view_scale", "设置渲染像素/逻辑像素汇率",
                {
                    {"type", "object"},
                    {"properties", {{"scale", {{"type", "number"},
                                               {"exclusiveMinimum", 0}}}}},
                    {"required", nlohmann::json::array({"scale"})},
                },
                state_props({{"view_scale", "number"}})
            ),
            [&host](const nlohmann::json& params) {
                ActionResult result;
                double scale = 1.0;
                if (!read_number(params, "scale", 1.0, scale, result)) {
                    return result;
                }
                if (scale <= 0.0) {
                    fail(result, "invalid_params", "scale must be positive");
                    return result;
                }
                result = run_on_render_thread(
                    host, [scale](HeadlessRenderKernel& k) {
                        return k.set_view_scale(static_cast<float>(scale));
                    }
                );
                result.state = {{"view_scale", scale}};
                return result;
            }
        )) {
        return false;
    }

    if (!register_one(
            actions,
            make_spec(
                "render.set_height_source", "选择高程属性列（索引同属性表）",
                {
                    {"type", "object"},
                    {"properties", {{"index", {{"type", "integer"},
                                               {"minimum", 0}, {"maximum", 1}}}}},
                    {"required", nlohmann::json::array({"index"})},
                },
                state_props({{"height_source", "integer"}})
            ),
            [&host](const nlohmann::json& params) {
                ActionResult result;
                long long index = 0;
                if (!read_int(params, "index", 0, index, result)) return result;
                if (index < 0 || index > 1) {
                    fail(result, "invalid_params", "index must be 0 or 1");
                    return result;
                }
                long long applied = -1;
                const int rc = host.invoke([&](HeadlessRenderKernel& k) {
                    k.set_height_source(static_cast<int>(index));
                    applied = k.render_state().height_source;
                    return 0;
                });
                if (rc != 0) {
                    fail(result, "internal", "engine is not running");
                    return result;
                }
                result.ok = true;
                result.state = {{"height_source", applied}};
                return result;
            }
        )) {
        return false;
    }

    if (!register_one(
            actions,
            make_spec(
                "render.set_color_source", "选择着色属性列（索引同属性表）",
                {
                    {"type", "object"},
                    {"properties", {{"index", {{"type", "integer"},
                                               {"minimum", 0}, {"maximum", 1}}}}},
                    {"required", nlohmann::json::array({"index"})},
                },
                state_props({{"color_source", "integer"}})
            ),
            [&host](const nlohmann::json& params) {
                ActionResult result;
                long long index = 0;
                if (!read_int(params, "index", 0, index, result)) return result;
                if (index < 0 || index > 1) {
                    fail(result, "invalid_params", "index must be 0 or 1");
                    return result;
                }
                long long applied = -1;
                const int rc = host.invoke([&](HeadlessRenderKernel& k) {
                    k.set_color_source(static_cast<int>(index));
                    applied = k.render_state().color_source;
                    return 0;
                });
                if (rc != 0) {
                    fail(result, "internal", "engine is not running");
                    return result;
                }
                result.ok = true;
                result.state = {{"color_source", applied}};
                return result;
            }
        )) {
        return false;
    }

    if (!register_one(
            actions,
            make_spec(
                "render.set_height_exaggeration", "设置高度夸张系数（>0）",
                {
                    {"type", "object"},
                    {"properties", {{"mult", {{"type", "number"},
                                              {"exclusiveMinimum", 0}}}}},
                    {"required", nlohmann::json::array({"mult"})},
                },
                state_props({{"height_mult", "number"}})
            ),
            [&host](const nlohmann::json& params) {
                ActionResult result;
                double mult = 1.0;
                if (!read_number(params, "mult", 1.0, mult, result)) {
                    return result;
                }
                if (mult <= 0.0) {
                    fail(result, "invalid_params", "mult must be positive");
                    return result;
                }
                float applied = 0.0f;
                const int rc = host.invoke([&](HeadlessRenderKernel& k) {
                    k.set_height_exaggeration(static_cast<float>(mult));
                    applied = k.render_state().height_mult;
                    return 0;
                });
                if (rc != 0) {
                    fail(result, "internal", "engine is not running");
                    return result;
                }
                result.ok = true;
                result.state = {{"height_mult", applied}};
                return result;
            }
        )) {
        return false;
    }

    return register_one(
        actions,
        make_spec(
            "render.set_background", "设置背景色（RGBA，0..1）",
            {
                {"type", "object"},
                {"properties",
                 {{"r", {{"type", "number"}, {"minimum", 0}, {"maximum", 1}}},
                  {"g", {{"type", "number"}, {"minimum", 0}, {"maximum", 1}}},
                  {"b", {{"type", "number"}, {"minimum", 0}, {"maximum", 1}}},
                  {"a", {{"type", "number"}, {"minimum", 0}, {"maximum", 1}}}}},
                {"required", nlohmann::json::array({"r", "g", "b"})},
            },
            {{"background", number_array(4)}}
        ),
        [&host](const nlohmann::json& params) {
            ActionResult result;
            double r = 0, g = 0, b = 0, a = 1;
            if (!read_number(params, "r", 0, r, result) ||
                !read_number(params, "g", 0, g, result) ||
                !read_number(params, "b", 0, b, result) ||
                !read_number(params, "a", 1.0, a, result)) {
                return result;
            }
            if (r < 0 || r > 1 || g < 0 || g > 1 || b < 0 || b > 1 || a < 0 || a > 1) {
                fail(result, "invalid_params", "颜色通道必须在 0 到 1 之间");
                return result;
            }
            result = run_on_render_thread(
                host, [=](HeadlessRenderKernel& k) {
                    k.set_background(
                        static_cast<float>(r),
                        static_cast<float>(g),
                        static_cast<float>(b),
                        static_cast<float>(a)
                    );
                    return 0;
                }
            );
            result.state = {{"background", nlohmann::json::array({r, g, b, a})}};
            return result;
        }
    );
}

/// 交互查询 / 导出 / 缓存族。
bool register_query_actions(
    command::ActionRegistry& actions, EngineHost& host) {
    if (!register_one(
            actions,
            make_spec(
                "pick.point",
                "屏幕坐标拾取：返回命中的点 [x,y,z,value]；未命中不是错误",
                {
                    {"type", "object"},
                    {"properties",
                     {{"x", {{"type", "number"}}},
                      {"y", {{"type", "number"}}},
                      {"tolerance", {{{"type", "number"},
                                     {"exclusiveMinimum", 0}}}}}},
                    {"required", nlohmann::json::array({"x", "y"})},
                },
                pick_point_state_props()
            ),
            [&host](const nlohmann::json& params) {
                ActionResult result;
                double x = 0.0;
                double y = 0.0;
                double tolerance = 20.0;
                if (!read_number(params, "x", 0.0, x, result) ||
                    !read_number(params, "y", 0.0, y, result) ||
                    !read_number(params, "tolerance", 20.0, tolerance, result)) {
                    return result;
                }
                if (tolerance <= 0.0) {
                    fail(result, "invalid_params", "tolerance must be positive");
                    return result;
                }
                /*
                 * 语义：ok 表示「查询已执行」，命中与否放在 state.hit。
                 * 把未命中当 ok=false 会诱导 agent 重试或当成故障，
                 * 而“容差内没有点”是正常结果。
                 */
                double point[4]{};
                const int rc = host.invoke([&](HeadlessRenderKernel& k) {
                    float local[4]{};
                    const int status = k.pick_point(
                        static_cast<float>(x),
                        static_cast<float>(y),
                        static_cast<float>(tolerance),
                        local
                    );
                    if (status == 1) {
                        const auto& header = k.dataset_header();
                        point[0] = header.origin_x + local[0];
                        point[1] = header.origin_y + local[1];
                        point[2] = header.origin_z + local[2];
                        point[3] = local[3];
                    }
                    return status;
                });
                if (rc < 0) {
                    fail(
                        result,
                        rc == -2 ? "internal" : "rejected",
                        rc == -2 ? "engine is not running"
                                 : "pick failed (code " + std::to_string(rc) +
                                       ")"
                    );
                    return result;
                }
                const bool hit = rc == 1;
                result.ok = true;
                result.state = {
                    {"hit", hit},
                    {"screen", nlohmann::json::array({x, y})},
                    {"point",
                     hit ? nlohmann::json::array({point[0], point[1], point[2],
                                                  point[3]})
                         : nlohmann::json(nullptr)},
                };
                return result;
            }
        )) {
        return false;
    }

    if (!register_one(
            actions,
            make_spec(
                "measure.region_stats",
                "统计矩形区域内的点：count/mean/min/max/std_dev/5 档直方图",
                {
                    {"type", "object"},
                    {"properties",
                     {{"min_x", {{"type", "number"}}},
                      {"max_x", {{"type", "number"}}},
                      {"min_y", {{"type", "number"}}},
                      {"max_y", {{"type", "number"}}}}},
                    {"required",
                     nlohmann::json::array(
                         {"min_x", "max_x", "min_y", "max_y"})},
                },
                region_stats_state_props()
            ),
            [&host](const nlohmann::json& params) {
                ActionResult result;
                double min_x = 0, max_x = 0, min_y = 0, max_y = 0;
                if (!read_number(params, "min_x", 0, min_x, result) ||
                    !read_number(params, "max_x", 0, max_x, result) ||
                    !read_number(params, "min_y", 0, min_y, result) ||
                    !read_number(params, "max_y", 0, max_y, result)) {
                    return result;
                }
                if (min_x > max_x || min_y > max_y) {
                    fail(result, "invalid_params", "区域下界不能大于上界");
                    return result;
                }
                // 统计当前加载的完整点集。与拾取、导出共用源坐标，
                // 避免全量拷贝，也避免磁盘文件被替换后与画面不一致。
                data::RegionStats stats;
                bool has_points = false;
                bool from_file = false;
                const int snapshot_rc = host.invoke([&](HeadlessRenderKernel& k) {
                    if (!k.has_dataset()) return -3;
                    const auto& header = k.dataset_header();
                    const data::RegionRect rect{
                        min_x - header.origin_x, max_x - header.origin_x,
                        min_y - header.origin_y, max_y - header.origin_y
                    };
                    from_file = !k.dataset_path().empty();
                    has_points = data::compute_region_stats(k.loaded_points(), rect, stats);
                    return 0;
                });
                if (snapshot_rc != 0) {
                    fail(
                        result,
                        snapshot_rc == -2 ? "internal" : "rejected",
                        snapshot_rc == -2 ? "engine is not running"
                                          : "no dataset loaded"
                    );
                    return result;
                }
                result.ok = true;
                result.state = {{"source", from_file ? "file" : "memory"}};
                result.state.update({
                    {"count", stats.count},
                    {"mean", stats.mean},
                    {"min", stats.min},
                    {"max", stats.max},
                    {"std_dev", stats.std_dev},
                    {"histogram", stats.histogram},
                    {"rect",
                     {{"min_x", min_x},
                      {"max_x", max_x},
                      {"min_y", min_y},
                      {"max_y", max_y}}},
                });
                if (!has_points) {
                    result.warnings.push_back("no points inside the rect");
                }
                return result;
            }
        )) {
        return false;
    }

    if (!register_one(
            actions,
            make_spec(
                "dataset.export", "导出当前数据集（默认 csv）。副作用：向调用方指定的"
                "任意路径写文件（覆盖同名文件）",
                {
                    {"type", "object"},
                    {"properties",
                     {{"path", {{"type", "string"}}},
                      {"format", {{"type", "string"}}}}},
                    {"required", nlohmann::json::array({"path"})},
                },
                state_props({{"exported", "boolean"}}),
                state_props({{"path", "string"}, {"format", "string"}})
            ),
            [&host](const nlohmann::json& params) {
                ActionResult result;
                std::string path;
                if (!read_string(params, "path", path, result)) return result;
                std::string format = "csv";
                if (!read_string(params, "format", format, result, false)) {
                    return result;
                }
                if (format != "csv" && format != "ply" && format != "CSV" && format != "PLY") {
                    fail(result, "invalid_params", "只支持 CSV 和 PLY 导出");
                    return result;
                }
                result = run_on_render_thread(
                    host, [&path, &format](HeadlessRenderKernel& k) {
                        return k.export_dataset(path, format);
                    }
                );
                result.evidence = {{"path", path}, {"format", format}};
                result.state = {{"exported", result.ok}};
                return result;
            }
        )) {
        return false;
    }

    return register_one(
        actions,
        make_spec(
            "cache.clear", "清空帧缓存并重建 GPU 点云上传。副作用：长耗时，"
            "期间可能丢一帧",
            {{"type", "object"}, {"properties", nlohmann::json::object()}},
            state_props({{"cleared", "boolean"}})
        ),
        [&host](const nlohmann::json&) {
            ActionResult result = run_on_render_thread(
                host,
                [](HeadlessRenderKernel& k) { return k.clear_tile_cache(); }
            );
            result.state = {{"cleared", result.ok}};
            return result;
        }
    );
}

/// 视口 / 诊断 / 证据。
bool register_viewport_actions(
    command::ActionRegistry& actions, EngineHost& host) {
    if (!register_one(
            actions,
            make_spec(
                "viewport.resize", "调整视口像素尺寸。副作用：重建交换链/纹理",
                {
                    {"type", "object"},
                    {"properties",
                     {{"width", {{"type", "integer"}, {"minimum", 1}}},
                      {"height", {{"type", "integer"}, {"minimum", 1}}}}},
                    {"required", nlohmann::json::array({"width", "height"})},
                },
                state_props({{"width", "integer"}, {"height", "integer"}})
            ),
            [&host](const nlohmann::json& params) {
                ActionResult result;
                long long width = 0;
                long long height = 0;
                if (!read_int(params, "width", 0, width, result) ||
                    !read_int(params, "height", 0, height, result)) {
                    return result;
                }
                if (width <= 0 || height <= 0) {
                    fail(result, "invalid_params", "width/height must be positive");
                    return result;
                }
                result = run_on_render_thread(
                    host, [=](HeadlessRenderKernel& k) {
                        return k.resize(
                            static_cast<std::uint32_t>(width),
                            static_cast<std::uint32_t>(height)
                        );
                    }
                );
                result.state = {{"width", width}, {"height", height}};
                return result;
            }
        )) {
        return false;
    }

    if (!register_one(
            actions,
            make_spec(
                "diagnostics.get", "读取相机/渲染/视口/LOD 状态（只读）",
                {{"type", "object"}, {"properties", nlohmann::json::object()}},
                diagnostics_state_props()
            ),
            [&host](const nlohmann::json&) {
                ActionResult result;
                nlohmann::json state = nlohmann::json::object();
                const int rc = host.invoke([&state](HeadlessRenderKernel& k) {
                    state["camera"] = camera_state_json(k);
                    state["render"] = render_state_json(k);
                    state["viewport"] = viewport_state_json(k);
                    state["has_dataset"] = k.has_dataset();
                    state["dataset_name"] = k.dataset_display_name();
                    state["dataset_kind"] = k.dataset_kind();
                    const auto lod = k.lod_state();
                    state["lod"] = {{"level_index", lod.level_index},
                                    {"level_count", lod.level_count},
                                    {"source_points", lod.source_points},
                                    {"drawn_points", lod.drawn_points},
                                    {"budget", lod.budget}};
                    return 0;
                });
                result.ok = rc == 0;
                if (!result.ok) {
                    fail(result, "internal", "engine is not running");
                    return result;
                }
                /*
                 * 帧耗时只有 EngineHost 知道（渲染线程在帧循环里写入原子量），
                 * kernel 侧没有计时字段。它是一次原子读，不碰 Vulkan 也不碰
                 * 内核可变态，因此在调用线程读是安全的；读到的语义是
                 * 「最近一次完成帧的渲染耗时」。必须在 rc==0 之后取，否则
                 * 引擎未运行时会把上一世的残留值当成当前读数。
                 */
                state["viewport"]["frame_time_ms"] = host.last_render_ms();
                state["viewport"]["publish_ms"] = host.last_publish_ms();
                // UI 拉取那一跳由前台驱动，只能在本帧已被读过才有意义；
                // 首次 invoke 前读到 0 代衿「还没人取过帧」，不是计时失败。
                state["viewport"]["to_ui_ms"] = host.last_to_ui_ms();
                result.state = std::move(state);
                return result;
            }
        )) {
        return false;
    }

    return register_one(
        actions,
        make_spec(
            "frame.capture_png",
            "把最近一帧编码成 PNG（base64，供视觉证据）。副作用：CPU 编码并"
            "分配与视口尺寸成比例的大缓冲",
            {{"type", "object"}, {"properties", nlohmann::json::object()}},
            state_props({{"captured", "boolean"}}),
            state_props({{"format", "string"}, {"byte_length", "integer"}, {"base64", "string"}})
        ),
        [&host](const nlohmann::json&) {
            ActionResult result;
            const auto frame = capture_viewport(host, false);
            if (!frame) {
                fail(result, "rejected", "当前没有可用帧");
                return result;
            }
            result.ok = true;
            result.evidence = {{"format", "png"},
                               {"byte_length", frame->png_bytes.size()},
                               {"base64", control::base64_encode(frame->png_bytes)}};
            result.state = {{"captured", true}};
            return result;
        }
    );
}

} // namespace

bool register_engine_actions(
    command::ActionRegistry& actions, EngineHost& host) {
    return register_camera_actions(actions, host) &&
        register_dataset_actions(actions, host) &&
        register_render_actions(actions, host) &&
        register_query_actions(actions, host) &&
        register_viewport_actions(actions, host);
}

} // namespace gs3d::ffi

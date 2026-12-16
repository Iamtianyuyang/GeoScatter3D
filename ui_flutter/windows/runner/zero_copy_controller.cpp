#include "zero_copy_controller.h"

namespace gs3d::runner {

std::int64_t ZeroCopyController::Attach(void* shared_handle,
                                        std::size_t width,
                                        std::size_t height) {
    // 句柄或尺寸非法就当作「本机不支持」，让调用方退回回读通路。
    if (registrar_ == nullptr || shared_handle == nullptr || width == 0 ||
        height == 0) {
        return -1;
    }

    // 重建前必须解绑：旧的纹理 id 指向不同尺寸的内容，复用会拉伸/越界。
    Detach();

    descriptor_ = SurfaceDescriptor{};
    descriptor_.handle = shared_handle;
    descriptor_.width = width;
    descriptor_.height = height;
    /*
     * 固定 BGRA8888：引擎侧的导出图像就是 VK_FORMAT_B8G8R8A8_UNORM
     * （见 ExternalPresentTarget 的创建）。两边格式必须一致，否则红蓝对调
     * 且不会有任何报错——只能靠人眼看出来。
     */
    descriptor_.format = SurfacePixelFormat::Bgra8888;

    texture_id_ = registrar_->Register(descriptor_);
    if (texture_id_ < 0) {
        // 注册失败就把状态收干净，别留一个「看起来已附着」的假象。
        descriptor_ = SurfaceDescriptor{};
        texture_id_ = -1;
    }
    return texture_id_;
}

bool ZeroCopyController::MarkFrame() {
    if (registrar_ == nullptr || texture_id_ < 0) {
        return false;
    }
    /*
     * 每帧都要标记。不标记的话合成器会一直复用上一次采样的结果——现象是
     * 画面停在第一帧，而且完全不报错。
     */
    return registrar_->MarkFrame(texture_id_);
}

void ZeroCopyController::Detach() {
    if (registrar_ == nullptr || texture_id_ < 0) {
        return;
    }
    const std::int64_t id = texture_id_;
    texture_id_ = -1;
    registrar_->Unregister(id);
}

}  // namespace gs3d::runner

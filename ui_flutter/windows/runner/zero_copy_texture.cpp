#include "zero_copy_texture.h"

#include <utility>

namespace {

/// 从 EncodableValue 里取整数（Dart 的 int 在 Windows 通道上是 int64_t 或 int32_t）。
int64_t GetInt(const flutter::EncodableMap& args, const char* key) {
  const auto it = args.find(flutter::EncodableValue(key));
  if (it == args.end()) {
    return 0;
  }
  if (const auto* value = std::get_if<int32_t>(&it->second)) {
    return *value;
  }
  if (const auto* value = std::get_if<int64_t>(&it->second)) {
    return *value;
  }
  return 0;
}

}  // namespace

ZeroCopyTexture::ZeroCopyTexture(flutter::PluginRegistrarWindows* registrar,
                                 flutter::BinaryMessenger* messenger)
    : registrar_(registrar->texture_registrar()) {
  channel_ = std::make_unique<flutter::MethodChannel<Value>>(
      messenger, "com.geoscatter3d.ui_flutter/surface",
      &flutter::StandardMethodCodec::GetInstance());
  channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<Value>& call,
             std::unique_ptr<flutter::MethodResult<Value>> result) {
        HandleMethodCall(call, std::move(result));
      });
}

ZeroCopyTexture::~ZeroCopyTexture() {
  if (channel_) {
    channel_->SetMethodCallHandler(nullptr);
  }
  Detach();
}

void ZeroCopyTexture::Detach() {
  if (texture_id_ < 0) {
    return;
  }
  const int64_t id = texture_id_;
  texture_id_ = -1;
  // 异步解绑：回调里不释放 texture_，它由本对象持有到析构。
  registrar_->UnregisterTexture(id, []() {});
}

void ZeroCopyTexture::HandleMethodCall(
    const flutter::MethodCall<Value>& call,
    std::unique_ptr<flutter::MethodResult<Value>> result) {
  const std::string& method = call.method_name();

  if (method == "attach") {
    const auto* args = std::get_if<flutter::EncodableMap>(call.arguments());
    if (args == nullptr) {
      result->Error("invalid_args", "attach requires an argument map");
      return;
    }
    const int64_t handle = GetInt(*args, "dxgiSharedHandle");
    const int64_t width = GetInt(*args, "width");
    const int64_t height = GetInt(*args, "height");
    if (handle == 0 || width <= 0 || height <= 0) {
      result->Error("invalid_args",
                    "attach requires dxgiSharedHandle/width/height");
      return;
    }

    // 重建前先解绑旧的：尺寸/句柄都换了，旧纹理不能复用。
    Detach();

    /*
     * 描述符只需构造一次：句柄在引擎侧的生命周期内保持有效，Flutter 每次
     * 合成时来取描述符，返回同一个指针即可。
     *
     * format 固定 BGRA8888：引擎侧的导出图像格式就是 VK_FORMAT_B8G8R8A8_UNORM
     * （见 ExternalPresentTarget::create 的调用方），两侧必须一致，否则颜色通道
     * 会互换。
     */
    descriptor_ = {};
    descriptor_.struct_size = sizeof(descriptor_);
    descriptor_.handle = reinterpret_cast<void*>(static_cast<uintptr_t>(handle));
    descriptor_.width = static_cast<size_t>(width);
    descriptor_.height = static_cast<size_t>(height);
    descriptor_.visible_width = descriptor_.width;
    descriptor_.visible_height = descriptor_.height;
    descriptor_.format = kFlutterDesktopPixelFormatBGRA8888;
    descriptor_.release_callback = nullptr;
    descriptor_.release_context = nullptr;

    texture_ = std::make_unique<flutter::TextureVariant>(
        flutter::GpuSurfaceTexture(
            kFlutterDesktopGpuSurfaceTypeDxgiSharedHandle,
            [this](size_t /*width*/, size_t /*height*/) { return &descriptor_; }));

    texture_id_ = registrar_->RegisterTexture(texture_.get());
    if (texture_id_ < 0) {
      texture_.reset();
      result->Error("register_failed", "RegisterTexture returned a negative id");
      return;
    }
    result->Success(Value(flutter::EncodableMap{
        {Value("textureId"), Value(texture_id_),
         },
    }));
    return;
  }

  if (method == "detach") {
    Detach();
    result->Success();
    return;
  }

  if (method == "markFrame") {
    /*
     * 每帧一次：告诉合成器共享纹理有新内容。不标记的话画面会永远停在第一帧
     * ——这是 Window 外部纹理与 Android SurfaceProducer 最大的行为差异。
     */
    if (texture_id_ < 0) {
      result->Error("no_texture", "markFrame before attach");
      return;
    }
    if (!registrar_->MarkTextureFrameAvailable(texture_id_)) {
      result->Error("mark_failed", "MarkTextureFrameAvailable failed");
      return;
    }
    result->Success();
    return;
  }

  if (method == "resize") {
    // 纹理尺寸由引擎分配，改尺寸必须重建整条链路（见 Dart 侧的说明）。
    result->Error("unsupported", "resize requires detach + attach");
    return;
  }

  result->NotImplemented();
}

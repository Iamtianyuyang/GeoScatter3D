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
    : registrar_(registrar->texture_registrar()), controller_(this) {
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
  // 先解绑纹理再销毁 variant：合成器可能还在用回调取描述符。
  controller_.Detach();
  texture_.reset();
}

std::int64_t ZeroCopyTexture::Register(
    const gs3d::runner::SurfaceDescriptor& descriptor) {
  /*
   * 描述符只需构造一次：句柄在引擎侧的生命周期内保持有效，Flutter 每次
   * 合成时来取描述符，返回同一个指针即可。
   */
  descriptor_ = {};
  descriptor_.struct_size = sizeof(descriptor_);
  descriptor_.handle = descriptor.handle;
  descriptor_.width = descriptor.width;
  descriptor_.height = descriptor.height;
  descriptor_.visible_width = descriptor.width;
  descriptor_.visible_height = descriptor.height;
  descriptor_.format =
      descriptor.format == gs3d::runner::SurfacePixelFormat::Rgba8888
          ? kFlutterDesktopPixelFormatRGBA8888
          : kFlutterDesktopPixelFormatBGRA8888;
  descriptor_.release_callback = nullptr;
  descriptor_.release_context = nullptr;

  texture_ = std::make_unique<flutter::TextureVariant>(flutter::GpuSurfaceTexture(
      kFlutterDesktopGpuSurfaceTypeDxgiSharedHandle,
      [this](size_t /*width*/, size_t /*height*/) { return &descriptor_; }));
  return registrar_->RegisterTexture(texture_.get());
}

bool ZeroCopyTexture::MarkFrame(std::int64_t texture_id) {
  if (texture_id < 0) {
    return false;
  }
  return registrar_->MarkTextureFrameAvailable(texture_id);
}

void ZeroCopyTexture::Unregister(std::int64_t texture_id) {
  // 异步解绑：回调里不释放 texture_，它由本对象持有到下一次 Register 或析构。
  registrar_->UnregisterTexture(texture_id, []() {});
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

    const std::int64_t texture_id = controller_.Attach(
        reinterpret_cast<void*>(static_cast<uintptr_t>(handle)),
        static_cast<size_t>(width), static_cast<size_t>(height));
    if (texture_id < 0) {
      result->Error("register_failed", "RegisterTexture rejected the surface");
      return;
    }
    result->Success(Value(flutter::EncodableMap{
        {Value("textureId"), Value(texture_id)},
    }));
    return;
  }

  if (method == "detach") {
    controller_.Detach();
    result->Success();
    return;
  }

  if (method == "markFrame") {
    if (!controller_.MarkFrame()) {
      result->Error("no_texture", "markFrame before a successful attach");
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

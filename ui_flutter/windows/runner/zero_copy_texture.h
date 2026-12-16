#ifndef RUNNER_ZERO_COPY_TEXTURE_H_
#define RUNNER_ZERO_COPY_TEXTURE_H_

#include <flutter/method_channel.h>
#include <flutter/plugin_registrar_windows.h>
#include <flutter/standard_method_codec.h>
#include <flutter/texture_registrar.h>

#include <cstdint>
#include <memory>

#include "zero_copy_controller.h"

/*
 * 把引擎导出的 DXGI 共享句柄注册成 Flutter 外部纹理（Windows 零拷贝呈现）。
 *
 * 为什么放在 runner 而不是引擎里：Flutter 的 TextureRegistrar 只存在于宿主
 * 进程的引擎对象上，`gs3d_ffi.dll` 拿不到它。所以方向是「引擎建可导出图像
 * → 导出 NT 句柄 → runner 把它注册成纹理」，与 Android 的
 * SurfaceProducer 方向相反。
 *
 * 通道协议（`com.geoscatter3d.ui_flutter/surface`）：
 *   attach   {engineHandle, width, height, dxgiSharedHandle} -> {textureId}
 *   detach   {textureId}                                     -> null
 *   markFrame{textureId}                                     -> null
 *   resize                                                    -> 未实现
 *
 * 安全约束：Dart 侧默认**不**启用这条路（GS3D_PRESENT_ZEROCOPY=1 才启用）。
 * 未启用时本对象只是挂了个通道处理器，从不注册纹理；即使注册失败，
 * Dart 侧也会退回 RGBA 回读——这条通路失败不能影响可用性。
 *
 * 本类只做两件事：把通道参数翻译成 [gs3d::runner::ZeroCopyController] 的
 * 调用，以及把它的 [gs3d::runner::SurfaceDescriptor] 翻译成 Flutter 的
 * `FlutterDesktopGpuSurfaceDescriptor`。**所有判定逻辑都在控制器里**
 * （有单元测试），这里只剩字段搬运。
 */
class ZeroCopyTexture final : public gs3d::runner::SurfaceRegistrar {
 public:
  ZeroCopyTexture(flutter::PluginRegistrarWindows* registrar,
                  flutter::BinaryMessenger* messenger);
  ~ZeroCopyTexture() override;

  ZeroCopyTexture(const ZeroCopyTexture&) = delete;
  ZeroCopyTexture& operator=(const ZeroCopyTexture&) = delete;

  // gs3d::runner::SurfaceRegistrar
  std::int64_t Register(
      const gs3d::runner::SurfaceDescriptor& descriptor) override;
  bool MarkFrame(std::int64_t texture_id) override;
  void Unregister(std::int64_t texture_id) override;

 private:
  using Value = flutter::EncodableValue;

  void HandleMethodCall(const flutter::MethodCall<Value>& call,
                        std::unique_ptr<flutter::MethodResult<Value>> result);

  flutter::TextureRegistrar* registrar_ = nullptr;
  std::unique_ptr<flutter::MethodChannel<Value>> channel_;
  // TextureRegistrar 只认 TextureVariant（std::variant），GpuSurfaceTexture
  // 必须装在里面注册；它不持有所有权，所以本类要保住。
  std::unique_ptr<flutter::TextureVariant> texture_;
  FlutterDesktopGpuSurfaceDescriptor descriptor_{};
  gs3d::runner::ZeroCopyController controller_;
};

#endif  // RUNNER_ZERO_COPY_TEXTURE_H_

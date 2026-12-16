#ifndef RUNNER_ZERO_COPY_TEXTURE_H_
#define RUNNER_ZERO_COPY_TEXTURE_H_

#include <flutter/method_channel.h>
#include <flutter/plugin_registrar_windows.h>
#include <flutter/standard_method_codec.h>
#include <flutter/texture_registrar.h>

#include <cstdint>
#include <memory>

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
 * 同步：`attach` 时引擎侧必须已经 vkWaitForFences 等 GPU 完成（引擎的
 * external_present_copy 内部做了），否则 Flutter 会读到半帧。句柄所有权在
 * 引擎的 ExternalPresentTarget 里，本类只借用，不关闭。
 */
class ZeroCopyTexture {
 public:
  ZeroCopyTexture(flutter::PluginRegistrarWindows* registrar,
                  flutter::BinaryMessenger* messenger);
  ~ZeroCopyTexture();

  ZeroCopyTexture(const ZeroCopyTexture&) = delete;
  ZeroCopyTexture& operator=(const ZeroCopyTexture&) = delete;

 private:
  using Value = flutter::EncodableValue;

  void HandleMethodCall(const flutter::MethodCall<Value>& call,
                        std::unique_ptr<flutter::MethodResult<Value>> result);
  void Detach();

  flutter::TextureRegistrar* registrar_ = nullptr;
  std::unique_ptr<flutter::MethodChannel<Value>> channel_;
  std::unique_ptr<flutter::TextureVariant> texture_;
  // TextureRegistrar 只认 TextureVariant（std::variant），GpuSurfaceTexture
  // 必须装在里面注册。
  FlutterDesktopGpuSurfaceDescriptor descriptor_{};
  int64_t texture_id_ = -1;
};

#endif  // RUNNER_ZERO_COPY_TEXTURE_H_

/*
 * 零拷贝外部纹理的控制器判定逻辑（不依赖 Flutter）。
 *
 * 为什么要有这组用例：这条通路的三个失败都不会报错，只会让人看到黑屏、
 * 画面停在第一帧、或者红蓝对调——而本环境启动不了 GUI 进程，没法用眼睛发现。
 * 控制器把「描述符怎么填」「什么时候必须标记」「重建前必须解绑」这些判定
 * 从 Flutter 类型里剥出来，于是可以用假注册器逐条钉住。
 *
 * 剩下真正需要人眼确认的只有一件事：Flutter 合成器是否把 DXGI 共享句柄
 * 画对了。那是 Flutter 的职责，不是本项目的。
 */
#include "zero_copy_controller.h"

#include <catch2/catch_test_macros.hpp>

#include <cstdint>
#include <vector>

namespace {

using gs3d::runner::SurfaceDescriptor;
using gs3d::runner::SurfacePixelFormat;
using gs3d::runner::SurfaceRegistrar;
using gs3d::runner::ZeroCopyController;

/// 记录调用流水的假注册器；next_id 决定注册是否「成功」。
class FakeRegistrar final : public SurfaceRegistrar {
 public:
  std::int64_t next_id = 7;
  std::vector<SurfaceDescriptor> registered;
  std::vector<std::int64_t> marked;
  std::vector<std::int64_t> unregistered;

  std::int64_t Register(const SurfaceDescriptor& descriptor) override {
    registered.push_back(descriptor);
    return next_id;
  }
  bool MarkFrame(std::int64_t texture_id) override {
    marked.push_back(texture_id);
    return texture_id == next_id;
  }
  void Unregister(std::int64_t texture_id) override {
    unregistered.push_back(texture_id);
  }
};

}  // namespace

TEST_CASE("zero-copy controller publishes the engine surface descriptor",
          "[present]")
{
  FakeRegistrar registrar;
  ZeroCopyController controller(&registrar);

  void* const handle = reinterpret_cast<void*>(static_cast<std::uintptr_t>(0x1234));
  const std::int64_t id = controller.Attach(handle, 1196, 591);

  CHECK(id == 7);
  CHECK(controller.texture_id() == 7);
  REQUIRE(registrar.registered.size() == 1);
  const auto& descriptor = registrar.registered.front();
  // 句柄必须原样透传：填错就是黑屏。
  CHECK(descriptor.handle == handle);
  CHECK(descriptor.width == 1196);
  CHECK(descriptor.height == 591);
  /*
   * 必须是 BGRA：引擎侧导出图像是 VK_FORMAT_B8G8R8A8_UNORM。这条写错不会
   * 报任何错，只会红蓝对调。
   */
  CHECK(descriptor.format == SurfacePixelFormat::Bgra8888);
}

TEST_CASE("zero-copy controller requires a mark for every frame", "[present]")
{
  FakeRegistrar registrar;
  ZeroCopyController controller(&registrar);

  // 未附着时标记必须失败，不能假装成功——否则调用方会以为画面在更新。
  CHECK_FALSE(controller.MarkFrame());

  controller.Attach(reinterpret_cast<void*>(1), 64, 64);
  CHECK(controller.MarkFrame());
  CHECK(controller.MarkFrame());
  CHECK(registrar.marked == std::vector<std::int64_t>{7, 7});
}

TEST_CASE("zero-copy controller unregisters before rebuilding", "[present]")
{
  FakeRegistrar registrar;
  ZeroCopyController controller(&registrar);

  controller.Attach(reinterpret_cast<void*>(1), 64, 64);
  registrar.next_id = 8;
  // 尺寸变化：必须先解绑旧的，否则合成器会用 64x64 的纹理去采样新尺寸。
  const std::int64_t second = controller.Attach(reinterpret_cast<void*>(2), 128, 128);

  CHECK(second == 8);
  CHECK(registrar.unregistered == std::vector<std::int64_t>{7});
  REQUIRE(registrar.registered.size() == 2);
  CHECK(registrar.registered.back().width == 128);
  CHECK(registrar.registered.back().handle == reinterpret_cast<void*>(2));

  controller.Detach();
  controller.Detach();  // 幂等：不许重复解绑
  CHECK(registrar.unregistered == std::vector<std::int64_t>({7, 8}));
}

TEST_CASE("zero-copy controller rejects bad input without touching the platform",
          "[present]")
{
  FakeRegistrar registrar;
  ZeroCopyController controller(&registrar);

  CHECK(controller.Attach(nullptr, 64, 64) < 0);
  CHECK(controller.Attach(reinterpret_cast<void*>(1), 0, 64) < 0);
  CHECK(controller.Attach(reinterpret_cast<void*>(1), 64, 0) < 0);
  // 非法输入不该让平台层看到任何注册请求。
  CHECK(registrar.registered.empty());
  CHECK(controller.texture_id() < 0);
}

TEST_CASE("zero-copy controller clears state when registration fails",
          "[present]")
{
  FakeRegistrar registrar;
  registrar.next_id = -1;  // 平台拒绝注册
  ZeroCopyController controller(&registrar);

  CHECK(controller.Attach(reinterpret_cast<void*>(1), 64, 64) < 0);
  // 失败后不能留下「看起来已附着」的假象：id 负数、描述符清空、不标记。
  CHECK(controller.texture_id() < 0);
  CHECK(controller.descriptor().handle == nullptr);
  CHECK_FALSE(controller.MarkFrame());
  CHECK(registrar.marked.empty());

  // 注册器缺位（未接线）也必须安全降级，不能崩。
  ZeroCopyController orphan(nullptr);
  CHECK(orphan.Attach(reinterpret_cast<void*>(1), 64, 64) < 0);
  CHECK_FALSE(orphan.MarkFrame());
  orphan.Detach();
}

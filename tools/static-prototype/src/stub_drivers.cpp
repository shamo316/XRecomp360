// Three drivers for a machine with one fixed screen, one pad and one stereo output. They show where
// a console backend plugs in, and use nothing but the C++ library. They play and show nothing.
//
// Pick them with --ui.driver=console --apu.driver=console --hid.drivers=console.
#include <atomic>
#include <array>
#include <chrono>
#include <condition_variable>
#include <cstdio>
#include <mutex>
#include <thread>

#include <rex/apu/audio_driver.h>
#include <rex/driver_context.h>
#include <rex/driver_module.h>
#include <rex/driver_registration.h>
#include <rex/hid/input_driver.h>
#include <rex/ui/ui_driver.h>

namespace {

using namespace rex;

class ConsoleUI final : public ui::IUIDriver {
 public:
  std::string_view GetName() const override { return "console"; }
  Result<void> Initialize(IDriverContext&) override { return Ok(); }
  void Shutdown() override {}
  bool HasDisplay() const override { return true; }
  Result<void> OpenWindow(const ui::WindowConfig&) override {
    std::fprintf(stderr, "[console] screen opened\n");
    open_ = true;
    return Ok();
  }
  void CloseUIWindow() override { open_ = false; }
  // The screen has one size and no pointer, so the rest of the window calls have nothing to do.
  void SetTitle(std::string_view) override {}
  void SetSize(u32, u32) override {}
  void SetLimits(u32, u32, ui::AspectRatio) override {}
  void SetFullscreen(bool, bool, i32, u32, u32) override {}
  void RaiseWindow() override {}
  void SetCursorShape(bool, ui::CursorShape) override {}
  void SetPointerMode(PointerMode) override {}
  void CaptureMouse(bool) override {}
  f32 GetContentScale() const override { return 1; }
  ui::WindowSize GetWindowSize() const override {
    return open_ ? ui::WindowSize{1920, 1080} : ui::WindowSize{};
  }
  bool HasFocus() const override { return open_; }
  void SetTextInputActive(bool) override {}
  // NativeWindow has no type for a screen without a window. This is one of the SDK changes needed.
  Result<NativeWindow> GetNativeWindow() const override { return NativeWindow{}; }
  bool WaitEvents(ui::IUIEventListener&, u32 timeout_ms) override {
    std::unique_lock lock(mutex_);
    wake_.wait_for(lock, std::chrono::milliseconds(timeout_ms), [this] { return woken_; });
    woken_ = false;
    return true;
  }
  void WakeUp() override {
    std::lock_guard lock(mutex_);
    woken_ = true;
    wake_.notify_all();
  }
  Result<u32> ShowMessageBox(MessageType, std::string_view title, std::string_view body,
                             std::span<const std::string>) override {
    std::fprintf(stderr, "[console] message: %.*s: %.*s\n", int(title.size()), title.data(),
                 int(body.size()), body.data());
    return 0u;
  }
  Result<std::vector<std::filesystem::path>> ShowFileDialog(const ui::FileDialogConfig&) override {
    return std::vector<std::filesystem::path>{};
  }
  std::vector<ui::Monitor> GetDisplays() override {
    ui::Monitor tv;
    tv.name = "Console screen";
    tv.width = tv.usable_width = 1920;
    tv.height = tv.usable_height = 1080;
    tv.refresh_rate = 60;
    return {tv};
  }
  std::vector<platform::HostLocale> GetPreferredLocales() override { return {{"en", "US"}}; }
  std::string GetClipboardText() override { return {}; }
  void SetClipboardText(std::string_view) override {}

 private:
  std::atomic<bool> open_ = false;
  std::mutex mutex_;
  std::condition_variable wake_;
  bool woken_ = false;
};

// Asks for 256 stereo samples at a time from its own thread, as a blocking audio output would.
class ConsoleAudio final : public apu::IAudioDriver {
 public:
  std::string_view GetName() const override { return "console"; }
  Result<void> Initialize(IDriverContext&) override { return Ok(); }
  void Shutdown() override { CloseDevice(); }
  Result<u32> OpenDevice(u32, apu::AudioFill fill) override {
    CloseDevice();
    fill_ = std::move(fill);
    running_ = true;
    thread_ = std::thread([this] {
      std::array<f32, 2 * apu::kAudioChannelSamples> block;
      auto next = std::chrono::steady_clock::now();
      while (running_) {
        fill_(block, 2);
        ++blocks_;
        next += std::chrono::microseconds(1'000'000 * apu::kAudioChannelSamples /
                                          apu::kAudioSampleRate);
        std::this_thread::sleep_until(next);
      }
    });
    return 2u;
  }
  void CloseDevice() override {
    if (thread_.joinable()) {
      running_ = false;
      thread_.join();
      std::fprintf(stderr, "[console] audio blocks pulled: %u\n", blocks_);
    }
    fill_ = nullptr;
  }
  bool IsDeviceLost() const override { return false; }

 private:
  apu::AudioFill fill_;
  std::atomic<bool> running_ = false;
  u32 blocks_ = 0;
  std::thread thread_;
};

class ConsoleInput final : public hid::IInputDriver {
 public:
  std::string_view GetName() const override { return "console"; }
  Result<void> Initialize(IDriverContext&) override { return Ok(); }
  void Shutdown() override {}
  u64 GetDeviceRevision() const override { return 1; }
  void EnumerateDevices(std::vector<hid::PadDevice>& out) override {
    out.clear();
    hid::PadDevice pad;
    pad.id = {1};
    pad.name = "Console pad";
    pad.info.type = hid::PadType::kPS5;
    out.push_back(pad);
  }
  Result<hid::PadState> GetDeviceState(hid::PadDeviceID) override { return hid::PadState{}; }
  Result<hid::PadCapabilities> GetDeviceCapabilities(hid::PadDeviceID) override {
    return hid::PadCapabilities{};
  }
  Result<void> SetDeviceVibration(hid::PadDeviceID, const hid::PadVibration&) override {
    return Ok();
  }
};

template <typename T>
std::unique_ptr<IDriver> Create() {
  return std::make_unique<T>();
}

constexpr std::array<DriverRegistration, 3> kDrivers = {
    DriverRegistration{DriverType::kUI, "console", {}, &Create<ConsoleUI>},
    DriverRegistration{DriverType::kAudio, "console", {}, &Create<ConsoleAudio>},
    DriverRegistration{DriverType::kInput, "console", {}, &Create<ConsoleInput>}};

class StubModule final : public Module, public IDriverModule {
 public:
  REX_MODULE_NAME("proto-console-drivers")
  REX_SERVES(::rex::IDriverModule)
  Result<void> Connect(IInterfaceFactory&) override { return Ok(); }
  std::span<const DriverRegistration> GetDrivers() const override { return kDrivers; }
};

}  // namespace

rex::IModule& StubDriverModule() {
  static StubModule module;
  return module;
}

// SPDX-License-Identifier: GPL-3.0-or-later
// Three drivers for the console: its one screen, its stereo output and the pads of the users who are signed in.
// The screen itself is opened by ReXGlue's Vulkan code. ../tests/fake_console.c stands in for the console's functions on Linux.
//
// Pick them with --ui.driver=console --apu.driver=console --hid.drivers=console.
#include "console_drivers.h"

#include <algorithm>
#include <array>
#include <atomic>
#include <chrono>
#include <cmath>
#include <condition_variable>
#include <cstdio>
#include <cstring>
#include <mutex>
#include <thread>

#include <rex/apu/audio_driver.h>
#include <rex/driver_context.h>
#include <rex/driver_module.h>
#include <rex/driver_registration.h>
#include <rex/hid/input_driver.h>
#include <rex/ui/ui_driver.h>

#include "console.h"

ConsoleReport console_report;
TriggerMenu trigger_menu;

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
  Result<NativeWindow> GetNativeWindow() const override { return NativeWindow{.type = NativeWindow::Type::kDisplay}; }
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

// Plays 48 kHz stereo in blocks of 256 samples. The output call waits until the console has room, which sets the pace.
class ConsoleAudio final : public apu::IAudioDriver {
 public:
  std::string_view GetName() const override { return "console"; }
  Result<void> Initialize(IDriverContext&) override { return Ok(); }
  void Shutdown() override { CloseDevice(); }
  Result<u32> OpenDevice(u32, apu::AudioFill fill) override {
    CloseDevice();
    const int started = sceAudioOutInit();
    handle_ = sceAudioOutOpen(console::kSystemUser, console::kMainPort, 0, apu::kAudioChannelSamples, apu::kAudioSampleRate, console::kS16Stereo);
    std::fprintf(stderr, "[console] sound: start 0x%08x, open 0x%08x\n", unsigned(started), unsigned(handle_));
    if (handle_ < 1) return Err<u32>(ErrorCategory::kRuntime, "the console did not open its sound output");
    fill_ = std::move(fill);
    lost_ = false;
    running_ = true;
    thread_ = std::thread([this] { Play(); });
    return 2u;
  }
  void CloseDevice() override {
    running_ = false;
    if (thread_.joinable()) thread_.join();
    if (handle_ > 0) sceAudioOutClose(handle_);
    handle_ = 0;
    fill_ = nullptr;
  }
  bool IsDeviceLost() const override { return lost_; }

 private:
  void Play() {
    std::array<f32, 2 * apu::kAudioChannelSamples> block;
    alignas(64) std::array<i16, 2 * apu::kAudioChannelSamples> samples;
    while (running_) {
      fill_(block, 2);
      int loudest[2] = {};
      for (size_t i = 0; i < block.size(); ++i) {
        samples[i] = static_cast<i16>(std::lrintf(std::clamp(block[i], -1.0f, 1.0f) * 32767.0f));
        loudest[i & 1] = std::max(loudest[i & 1], std::abs(int(samples[i])));
      }
      const int result = sceAudioOutOutput(handle_, samples.data());
      if (result < 0) {
        std::fprintf(stderr, "[console] the sound output stopped: 0x%08x\n", unsigned(result));
        lost_ = true;  // ReXGlue closes the device and tries again
        return;
      }
      ++console_report.blocks;
      const bool left = loudest[0] > 300, right = loudest[1] > 300;
      if (left && right) ++console_report.both;
      else if (left) ++console_report.left_only;
      else if (right) ++console_report.right_only;
    }
  }

  apu::AudioFill fill_;
  std::atomic<bool> running_ = false, lost_ = false;
  int handle_ = 0;
  std::thread thread_;
};

struct Button {
  u32 console;
  u16 pad;
};
// The pad has no Back button. Its touch pad, pressed, takes that place.
constexpr Button kButtons[] = {
    {0x4000, hid::kPadA}, {0x2000, hid::kPadB}, {0x8000, hid::kPadX}, {0x1000, hid::kPadY},
    {0x0010, hid::kPadDPadUp}, {0x0040, hid::kPadDPadDown}, {0x0080, hid::kPadDPadLeft}, {0x0020, hid::kPadDPadRight},
    {0x0400, hid::kPadLeftShoulder}, {0x0800, hid::kPadRightShoulder}, {0x0002, hid::kPadLeftThumb}, {0x0004, hid::kPadRightThumb},
    {0x0008, hid::kPadStart}, {0x100000, hid::kPadBack}};

// The pads of up to four signed-in users. ReXGlue makes one call at a time.
class ConsoleInput final : public hid::IInputDriver {
 public:
  std::string_view GetName() const override { return "console"; }
  Result<void> Initialize(IDriverContext&) override {
    const int users = sceUserServiceInitialize(nullptr), pads = scePadInit();
    std::fprintf(stderr, "[console] pads: users 0x%08x, start 0x%08x\n", unsigned(users), unsigned(pads));  // may only mean that it was started before
    return Ok();
  }
  void Shutdown() override {
    for (Slot& slot : slots_) Close(slot);
  }
  u64 GetDeviceRevision() const override {
    const_cast<ConsoleInput*>(this)->Refresh();
    return revision_;
  }
  void EnumerateDevices(std::vector<hid::PadDevice>& out) override {
    out.clear();
    for (const Slot& slot : slots_) {
      if (!slot.connected) continue;
      hid::PadDevice pad;
      pad.id = {slot.id};
      pad.name = "Console pad";
      pad.info.type = hid::PadType::kPS5;
      out.push_back(pad);
    }
  }
  Result<hid::PadState> GetDeviceState(hid::PadDeviceID id) override {
    Slot* slot = Find(id);
    console::Pad state{};
    if (!slot || !Read(*slot, state)) return Gone();
    hid::PadState out;
    const bool in_system_menu = state.buttons & 0x80000000;
    TriggerMenu::Answer menu;
    if (in_system_menu) trigger_menu.Pause();
    else menu = trigger_menu.Read(Place(*slot), state.buttons, state.trigger[0], state.trigger[1], TriggerMenu::Clock::now());
    if (menu.try_buzz) slot->feel.Try(TriggerFeel::Clock::now());
    if (menu.try_rumble) slot->rumble.Try(Rumble::Clock::now());
    if (!trigger_menu.is_open()) slot->rumble.StopTrying();
    Vibrate(*slot);  // its strength can have changed, or the sample is over
    Feel(*slot, state, in_system_menu ? TriggerChoice{} : trigger_menu.Now());
    if (in_system_menu) return out;  // believed to mean that the system's own menu has the pad
    if (menu.hidden) return out;  // connected, with nothing pressed
    state.buttons = (state.buttons & ~TriggerMenu::kTouchPad) | (menu.touch ? TriggerMenu::kTouchPad : 0);
    for (const Button& button : kButtons) {
      if (state.buttons & button.console) out.buttons |= button.pad;
    }
    out.left_trigger = state.trigger[0];
    out.right_trigger = state.trigger[1];
    // 0 to 255 becomes -32768 to 32767, and up becomes positive.
    const auto wide = [&](int i) { return static_cast<i16>(state.stick[i] * 257 - 32768); };
    out.thumb_lx = wide(0);
    out.thumb_ly = static_cast<i16>(~wide(1));
    out.thumb_rx = wide(2);
    out.thumb_ry = static_cast<i16>(~wide(3));
    Record(state);
    return out;
  }
  Result<hid::PadCapabilities> GetDeviceCapabilities(hid::PadDeviceID id) override {
    if (!Find(id)) return Gone();
    hid::PadCapabilities all;
    for (const Button& button : kButtons) all.supported.buttons |= button.pad;
    all.supported.left_trigger = all.supported.right_trigger = 0xFF;
    all.supported.thumb_lx = all.supported.thumb_ly = all.supported.thumb_rx = all.supported.thumb_ry = -1;
    all.motors = {0xFFFF, 0xFFFF};
    return all;
  }
  Result<void> SetDeviceVibration(hid::PadDeviceID id, const hid::PadVibration& motors) override {
    Slot* slot = Find(id);
    if (!slot) return Gone();
    const console::Vibration speeds{static_cast<u8>(motors.left_motor >> 8), static_cast<u8>(motors.right_motor >> 8)};
    slot->feel.Motors(speeds.large, speeds.small);
    slot->rumble.Game(speeds);
    Vibrate(*slot);
    return Ok();
  }

 private:
  using Clock = std::chrono::steady_clock;
  struct Slot {
    int user = -1, handle = -1;
    u64 id = 0;
    bool connected = false;
    console::Vibration speeds{};  // what the motors have now
    Rumble rumble;
    TriggerFeel feel;
    console::TriggerEffects effects{};  // what the pad has now, nothing at first
  };

  static std::unexpected<Error> Gone() { return std::unexpected(Error(ErrorCategory::kNotFound, "the pad is not connected")); }

  Slot* Find(hid::PadDeviceID id) {
    for (Slot& slot : slots_) {
      if (slot.connected && slot.id == id.value) return &slot;
    }
    return nullptr;
  }

  /// Once a second: who is signed in, and whose pad came back.
  void Refresh() {
    const auto now = Clock::now();
    if (now < next_refresh_) return;
    next_refresh_ = now + std::chrono::seconds(1);
    int users[4] = {-1, -1, -1, -1};
    if (sceUserServiceGetLoginUserIdList(users) != 0) return;
    for (size_t i = 0; i < slots_.size(); ++i) {
      Slot& slot = slots_[i];
      if (slot.user != users[i]) {
        Close(slot);
        slot.user = users[i];
      }
      if (slot.user == -1) continue;
      if (slot.handle < 0) Open(slot, i);
      console::Pad state{};
      if (slot.handle >= 0 && !slot.connected && scePadReadState(slot.handle, &state) == 0 && state.connected) {
        slot.connected = true;
        slot.id = ++last_id_;
        ++revision_;
      }
    }
  }

  void Open(Slot& slot, size_t place) {
    int handle = scePadOpen(slot.user, 0, 0, nullptr);
    if (unsigned(handle) == console::kPadAlreadyOpened) handle = scePadGetHandle(slot.user, 0, 0);
    if (handle < 0) {
      if (handle != last_error_) std::fprintf(stderr, "[console] the pad of user place %zu did not open: 0x%08x\n", place + 1, unsigned(handle));
      last_error_ = handle;
      return;
    }
    slot.handle = handle;
    const int mode = scePadSetVibrationMode(handle, console::kVibrationMode);
    std::fprintf(stderr, "[console] the pad of user place %zu is open, vibration mode 0x%08x\n", place + 1, unsigned(mode));
  }

  int Place(const Slot& slot) const { return int(&slot - slots_.data()); }

  void Close(Slot& slot) {
    trigger_menu.Gone(Place(slot));
    if (slot.handle >= 0) {
      if (slot.speeds.large || slot.speeds.small) Vibrate(slot, {});
      Feel(slot, {}, {});
      scePadClose(slot.handle);
    }
    if (slot.connected) ++revision_;
    slot = {};
  }

  bool Read(Slot& slot, console::Pad& state) {
    ++console_report.readings;
    const int result = scePadReadState(slot.handle, &state);
    if (result == 0 && state.connected) return true;
    if (result != 0 && console_report.bad_readings++ == 0) std::fprintf(stderr, "[console] the pad could not be read: 0x%08x\n", unsigned(result));
    slot.connected = false;
    slot.speeds = {};
    slot.rumble = {};
    slot.feel = {};
    slot.effects = {};  // a pad that comes back has none
    trigger_menu.Gone(Place(slot));
    ++revision_;
    return false;
  }

  /// Tells the pad only what changes.
  void Vibrate(Slot& slot) {
    const console::Vibration speeds = slot.rumble.At(trigger_menu.Rumble(), Rumble::Clock::now());
    if (speeds.large != slot.speeds.large || speeds.small != slot.speeds.small) Vibrate(slot, speeds);
  }
  void Vibrate(Slot& slot, console::Vibration speeds) {
    const int result = scePadSetVibration(slot.handle, &speeds);
    slot.speeds = speeds;
    ++console_report.vibrations;
    if (result != 0 && console_report.bad_vibrations++ == 0) std::fprintf(stderr, "[console] the motors could not be set: 0x%08x\n", unsigned(result));
  }

  /// Tells the pad only what changes. Each call is a message to it.
  void Feel(Slot& slot, const console::Pad& state, const TriggerChoice& choice) {
    if (trigger_refusals_ >= 3) return;
    const console::TriggerEffects effects = slot.feel.At(choice, state.trigger[0], state.trigger[1], TriggerFeel::Clock::now());
    if (std::memcmp(effects.effect, slot.effects.effect, sizeof effects.effect) == 0) return;
    const int result = scePadSetTriggerEffect(slot.handle, &effects);
    if (result != 0) {
      ++console_report.bad_trigger_effects;
      if (++trigger_refusals_ == 1) std::fprintf(stderr, "[console] the triggers could not be set: 0x%08x\n", unsigned(result));
      return;
    }
    trigger_refusals_ = 0;
    slot.effects = effects;
    if (++console_report.trigger_effects == 1) std::fprintf(stderr, "[console] the triggers push back\n");
    if (effects.effect[0].mode == console::kTriggerShakes || effects.effect[1].mode == console::kTriggerShakes) ++console_report.buzzes;
  }

  static void Record(const console::Pad& state) {
    console_report.buttons |= state.buttons;
    for (int i = 0; i < 4; ++i) {
      console_report.low[i] = std::min<int>(console_report.low[i], state.stick[i]);
      console_report.high[i] = std::max<int>(console_report.high[i], state.stick[i]);
    }
    for (int i = 0; i < 2; ++i) console_report.trigger[i] = std::max<int>(console_report.trigger[i], state.trigger[i]);
  }

  std::array<Slot, 4> slots_;
  Clock::time_point next_refresh_{};
  u64 revision_ = 1, last_id_ = 0;
  int last_error_ = 0, trigger_refusals_ = 0;
};

template <typename T>
std::unique_ptr<IDriver> Create() {
  return std::make_unique<T>();
}

constexpr std::array<DriverRegistration, 3> kDrivers = {
    DriverRegistration{DriverType::kUI, "console", {}, &Create<ConsoleUI>},
    DriverRegistration{DriverType::kAudio, "console", {}, &Create<ConsoleAudio>},
    DriverRegistration{DriverType::kInput, "console", {}, &Create<ConsoleInput>}};

class ConsoleModule final : public Module, public IDriverModule {
 public:
  REX_MODULE_NAME("recompforge-console-drivers")
  REX_SERVES(::rex::IDriverModule)
  Result<void> Connect(IInterfaceFactory&) override { return Ok(); }
  std::span<const DriverRegistration> GetDrivers() const override { return kDrivers; }
};

}  // namespace

rex::IModule& ConsoleDriverModule() {
  static ConsoleModule module;
  return module;
}

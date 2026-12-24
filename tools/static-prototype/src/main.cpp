// Static program prototype: every ReXGlue module is linked in and handed over as an object.
#include <vector>

#include <rex/app/title_app.h>
#include <rex/module.h>

#include PROTO_INIT_HEADER

// REX_DECLARE_MODULE's function, once per module, renamed by CMakeLists.txt.
#define PROTO_MODULE(id) extern "C" rex::IInterface* ReXCreateInterface_##id(const char*, rex::u32)
PROTO_MODULE(filesystem);
PROTO_MODULE(xam);
PROTO_MODULE(xbdm);
PROTO_MODULE(kernel);
PROTO_MODULE(hid);
PROTO_MODULE(apu);
PROTO_MODULE(ui);
PROTO_MODULE(gpu);
PROTO_MODULE(gpu_null);
#if PROTO_VULKAN
PROTO_MODULE(gpu_vulkan);
#endif
#if PROTO_SDL
PROTO_MODULE(hid_sdl3);
PROTO_MODULE(apu_sdl3);
PROTO_MODULE(ui_sdl3);
#endif

rex::IModule& StubDriverModule();

namespace {

rex::IModule* Get(rex::CreateInterfaceFn create) {
  return static_cast<rex::IModule*>(
      create(rex::IModule::kInterface.name, rex::IModule::kInterface.version));
}

class ProtoApp : public rex::app::TitleApp {
 public:
  ProtoApp() : TitleApp(PROTO_NAME, GetRecompiledModule()) {}

  // Each object takes the place of the library with its name.
  void OnRegisterCoreModules(std::vector<rex::IModule*>& modules) override {
    modules = {Get(ReXCreateInterface_filesystem), Get(ReXCreateInterface_xam),
               Get(ReXCreateInterface_xbdm), Get(ReXCreateInterface_kernel)};
  }
  // No library above core is loaded by name...
  void OnModules(std::vector<std::string>& modules) override { modules.clear(); }
  // ...because these serve the same interfaces. A driver whose module is connected is not loaded.
  void OnRegisterModules(std::vector<rex::IModule*>& modules) override {
    TitleApp::OnRegisterModules(modules);
    for (rex::CreateInterfaceFn create : {
             ReXCreateInterface_hid, ReXCreateInterface_apu, ReXCreateInterface_ui,
             ReXCreateInterface_gpu, ReXCreateInterface_gpu_null,
#if PROTO_VULKAN
             ReXCreateInterface_gpu_vulkan,
#endif
#if PROTO_SDL
             ReXCreateInterface_hid_sdl3, ReXCreateInterface_apu_sdl3, ReXCreateInterface_ui_sdl3,
#endif
         }) {
      modules.push_back(Get(create));
    }
    modules.push_back(&StubDriverModule());
  }
};

}  // namespace

REX_TITLE_APP(ProtoApp)
